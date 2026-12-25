package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

type fakeProvider struct {
	mu     sync.Mutex
	issued int
	err    error
}

const fakeServers = `[{"urls":["turn:relay.example:3478?transport=udp"],"username":"relay-user","credential":"relay-password"}]`

func (f *fakeProvider) Issue(context.Context, time.Duration) (json.RawMessage, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.err != nil {
		return nil, f.err
	}
	f.issued++
	return json.RawMessage(fakeServers), nil
}

func TestPhonesGetRelayAccessUntilTheCap(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	s.read()
	granted := `{"type":"relay","iceServers":` + fakeServers + `,"ttl":3600}`
	s.send(`{"type":"relay"}`)
	s.expect(granted)
	c.send(`{"type":"relay"}`)
	c.expect(granted)
	c = w.caregiver(p) // A new connection does not get a new allowance.
	c.send(`{"type":"relay"}`)
	c.expect(`{"type":"relay","error":"cap"}`)
	// Reaching the cap leaves the introduction itself working.
	c.send("0:hello")
	s.expect(`{"type":"joined","channel":2}`)
	s.expect("2:hello")
}

func TestRelayAccessNeedsAPlaceInARoom(t *testing.T) {
	w := newWorld(t)
	x := w.dial()
	x.send(`{"type":"relay"}`)
	x.expectClose(closeBadMessage)
	if w.fake.issued != 0 {
		t.Fatal("issued to a stranger")
	}
}

func TestCapSurvivesRestartsAndResetsMonthly(t *testing.T) {
	path := filepath.Join(t.TempDir(), "relay.json")
	clock := &clock{t: time.Date(2026, 5, 31, 23, 0, 0, 0, time.UTC)}
	fake := &fakeProvider{}
	start := func() *cappedRelay {
		t.Helper()
		r, err := newCappedRelay(fake, time.Hour, 3, path, clock.now)
		if err != nil {
			t.Fatal(err)
		}
		return r
	}
	issue := func(r *cappedRelay, want error) {
		t.Helper()
		if _, err := r.issue(t.Context()); !errors.Is(err, want) {
			t.Fatalf("got %v, want %v", err, want)
		}
	}
	r := start()
	issue(r, nil)
	issue(r, nil)
	r = start()
	issue(r, nil)
	issue(r, errCapReached)

	clock.advance(2 * time.Hour) // June
	issue(r, nil)
	clock.advance(-2 * time.Hour) // The clock was wrong: still June's allowance.
	issue(r, nil)
	issue(r, nil)
	issue(r, errCapReached)
}

func TestOnlyAClearRefusalIsHandedBack(t *testing.T) {
	fake := &fakeProvider{}
	r, err := newCappedRelay(fake, time.Hour, 5, filepath.Join(t.TempDir(), "relay.json"), time.Now)
	if err != nil {
		t.Fatal(err)
	}
	fake.err = fmt.Errorf("%w: status 401", errNotIssued)
	r.issue(t.Context())
	if r.count.Issued != 0 {
		t.Fatal("a refused request was counted")
	}
	fake.err = errors.New("timed out") // It may have been issued.
	r.issue(t.Context())
	if r.count.Issued != 1 {
		t.Fatal("an unclear answer was not counted")
	}
}

func TestCapUnderConcurrentRequests(t *testing.T) {
	fake := &fakeProvider{}
	r, err := newCappedRelay(fake, time.Hour, 10, filepath.Join(t.TempDir(), "relay.json"), time.Now)
	if err != nil {
		t.Fatal(err)
	}
	var all sync.WaitGroup
	for range 40 {
		all.Go(func() { r.issue(t.Context()) })
	}
	all.Wait()
	if fake.issued != 10 {
		t.Fatalf("issued %d, cap 10", fake.issued)
	}
}

func TestNothingIsIssuedWithoutACount(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "state", "relay.json")
	if _, err := newCappedRelay(&fakeProvider{}, time.Hour, 5, path, time.Now); err == nil {
		t.Fatal("started without a place for the count")
	}
	os.Mkdir(filepath.Dir(path), 0o700)
	os.WriteFile(path, []byte("{damaged"), 0o600)
	if _, err := newCappedRelay(&fakeProvider{}, time.Hour, 5, path, time.Now); err == nil {
		t.Fatal("started from a damaged count")
	}
	os.Remove(path)
	fake := &fakeProvider{}
	r, err := newCappedRelay(fake, time.Hour, 5, path, time.Now)
	if err != nil {
		t.Fatal(err)
	}
	os.RemoveAll(filepath.Dir(path))
	if _, err := r.issue(t.Context()); err == nil || fake.issued != 0 {
		t.Fatal("issued without counting")
	}
}

// Checks the request against Cloudflare's published interface, not the real service.
func TestCloudflareRequest(t *testing.T) {
	status, answer := http.StatusCreated, `{"iceServers": `+fakeServers+`}`
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		if r.Method != "POST" || r.URL.Path != "/v1/turn/keys/key-id/credentials/generate-ice-servers" ||
			r.Header.Get("Authorization") != "Bearer key-token" || string(body) != `{"ttl":3600}` {
			t.Errorf("unexpected request: %s %s %s", r.Method, r.URL.Path, body)
		}
		w.WriteHeader(status)
		io.WriteString(w, answer)
	}))
	defer web.Close()
	c := cloudflare{base: web.URL, keyID: "key-id", token: "key-token", http: web.Client()}
	got, err := c.Issue(t.Context(), time.Hour)
	if err != nil || string(got) != fakeServers {
		t.Fatalf("%s, %v", got, err)
	}
	status = http.StatusForbidden
	if _, err := c.Issue(t.Context(), time.Hour); !errors.Is(err, errNotIssued) {
		t.Fatalf("403: %v", err)
	}
	status = http.StatusBadGateway
	if _, err := c.Issue(t.Context(), time.Hour); err == nil || errors.Is(err, errNotIssued) {
		t.Fatalf("502: %v", err)
	}
	status, answer = http.StatusCreated, `{"iceServers":[]}`
	if _, err := c.Issue(t.Context(), time.Hour); err == nil {
		t.Fatal("accepted an empty list")
	}
}

func TestConfig(t *testing.T) {
	read := func(env map[string]string) error {
		_, err := readConfig(func(name string) string { return env[name] })
		return err
	}
	if err := read(nil); err != nil {
		t.Fatal(err)
	}
	key := map[string]string{"CLOUDFLARE_TURN_KEY_ID": "id", "CLOUDFLARE_TURN_KEY_TOKEN": "hidden-token"}
	err := read(key)
	if err == nil {
		t.Fatal("accepted a relay key without a cap")
	}
	if strings.Contains(err.Error(), "hidden-token") {
		t.Fatal("the error quotes the token")
	}
	key["RELAY_MONTHLY_CAP"] = "100"
	if err := read(key); err != nil {
		t.Fatal(err)
	}
	if read(map[string]string{"RELAY_TTL": "49h"}) == nil || read(map[string]string{"LOST_AFTER": "soon"}) == nil {
		t.Fatal("accepted a bad duration")
	}
}
