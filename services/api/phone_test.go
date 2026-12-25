package main

import (
	"bytes"
	"context"
	"crypto/ed25519"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/sayanb90/lullacast/services/api/internal/claim"
)

type clock struct {
	mu sync.Mutex
	t  time.Time
}

func (c *clock) now() time.Time {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.t
}

func (c *clock) advance(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.t = c.t.Add(d)
}

type safeBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (b *safeBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.b.Write(p)
}

func (b *safeBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.b.String()
}

type losses struct {
	mu  sync.Mutex
	ids []string
}

func (l *losses) StationLost(id string, _ time.Time) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.ids = append(l.ids, id)
}

func (l *losses) count() int {
	l.mu.Lock()
	defer l.mu.Unlock()
	return len(l.ids)
}

// world is a running server with a clock and a relay provider the test controls.
type world struct {
	*server
	t      *testing.T
	url    string
	clock  *clock
	losses *losses
	logs   *safeBuffer
	fake   *fakeProvider
}

func newWorld(t *testing.T) *world {
	t.Helper()
	w := &world{
		t:      t,
		clock:  &clock{t: time.Date(2026, 5, 31, 22, 0, 0, 0, time.UTC)},
		losses: &losses{},
		logs:   &safeBuffer{},
		fake:   &fakeProvider{},
	}
	cfg := config{maxConnections: 50, maxPerAddress: 20, lostAfter: 45 * time.Second, trustProxy: true}
	relay, err := newCappedRelay(w.fake, time.Hour, 2, filepath.Join(t.TempDir(), "relay.json"), w.clock.now)
	if err != nil {
		t.Fatal(err)
	}
	logger := slog.New(slog.NewJSONHandler(w.logs, &slog.HandlerOptions{Level: slog.LevelDebug}))
	w.server = newServer(cfg, logger, w.losses, relay, w.clock.now)
	web := httptest.NewUnstartedServer(nil)
	web.Config = newHTTPServer(cfg, logger, w.handler())
	web.Start()
	t.Cleanup(web.Close)
	w.url = web.URL
	return w
}

// phone is what the app will have to do.
type phone struct {
	t     *testing.T
	ws    *websocket.Conn
	nonce string
}

const phoneAddress = "203.0.113.77"

func (w *world) dial() *phone {
	w.t.Helper()
	ws, _, err := websocket.Dial(w.t.Context(), w.url+"/v1/link", &websocket.DialOptions{
		HTTPHeader: http.Header{"X-Forwarded-For": {phoneAddress}},
	})
	if err != nil {
		w.t.Fatal(err)
	}
	ws.SetReadLimit(1 << 20)
	w.t.Cleanup(func() { ws.CloseNow() })
	p := &phone{t: w.t, ws: ws}
	var challenge challengeMessage
	p.readInto(&challenge)
	p.nonce = challenge.Nonce
	return p
}

func (p *phone) send(text string) {
	p.t.Helper()
	// A failed write shows up as a close code on the next read.
	_ = p.ws.Write(p.t.Context(), websocket.MessageText, []byte(text))
}

func (p *phone) read() string {
	p.t.Helper()
	ctx, cancel := context.WithTimeout(p.t.Context(), 5*time.Second)
	defer cancel()
	_, data, err := p.ws.Read(ctx)
	if err != nil {
		p.t.Fatalf("read: %v", err)
	}
	return string(data)
}

func (p *phone) readInto(v any) {
	p.t.Helper()
	if err := json.Unmarshal([]byte(p.read()), v); err != nil {
		p.t.Fatal(err)
	}
}

func (p *phone) expect(want string) {
	p.t.Helper()
	if got := p.read(); got != want {
		p.t.Fatalf("got %.200q, want %.200q", got, want)
	}
}

// expectClose skips messages until the connection closes.
func (p *phone) expectClose(want websocket.StatusCode) {
	p.t.Helper()
	ctx, cancel := context.WithTimeout(p.t.Context(), 8*time.Second)
	defer cancel()
	for {
		if _, _, err := p.ws.Read(ctx); err != nil {
			if got := websocket.CloseStatus(err); got != want {
				p.t.Fatalf("closed with %v (%v), want %v", got, err, want)
			}
			return
		}
	}
}

const ready = `{"type":"ready","beat":10}`

// pair is what both phones hold after the QR code. Only the Station has key.
type pair struct {
	key    ed25519.PrivateKey
	secret []byte
	id     string
	join   ed25519.PrivateKey
}

func newPair(t *testing.T, seed byte) pair {
	t.Helper()
	key := ed25519.NewKeyFromSeed(bytes.Repeat([]byte{seed}, 32))
	secret := bytes.Repeat([]byte{seed + 100}, 32)
	join, err := claim.JoinKey(secret)
	if err != nil {
		t.Fatal(err)
	}
	return pair{key: key, secret: secret, join: join, id: claim.StationID(key.Public().(ed25519.PublicKey))}
}

func stationProof(key, join ed25519.PrivateKey, nonce string) string {
	joinPublic := join.Public().(ed25519.PublicKey)
	return string(encode(proofMessage{
		Type:      "station",
		Key:       claim.Encoding.EncodeToString(key.Public().(ed25519.PublicKey)),
		Join:      claim.Encoding.EncodeToString(joinPublic),
		Signature: claim.Encoding.EncodeToString(claim.SignStation(key, nonce, joinPublic)),
	}))
}

func caregiverProof(join ed25519.PrivateKey, id, nonce string) string {
	return string(encode(proofMessage{
		Type: "caregiver", Station: id,
		Signature: claim.Encoding.EncodeToString(claim.SignCaregiver(join, nonce, id)),
	}))
}

func (w *world) station(p pair) *phone {
	w.t.Helper()
	s := w.dial()
	s.send(stationProof(p.key, p.join, s.nonce))
	s.expect(ready)
	return s
}

func (w *world) caregiver(p pair) *phone {
	w.t.Helper()
	c := w.dial()
	c.send(caregiverProof(p.join, p.id, c.nonce))
	c.expect(ready)
	return c
}

// beat returns once the server has handled it.
func (w *world) beat(p *phone, c *conn) {
	w.t.Helper()
	p.send(`{"type":"beat"}`)
	w.eventually(func() bool { return c.silentFor(w.clock.now()) == 0 })
	// heard is set just before the beat itself is handled.
	if c.isStation() {
		w.eventually(func() bool {
			w.hub.mu.Lock()
			defer w.hub.mu.Unlock()
			return c.room.lastBeat.Equal(w.clock.now())
		})
	}
}

func (w *world) room(id string) *room {
	w.hub.mu.Lock()
	defer w.hub.mu.Unlock()
	return w.hub.rooms[id]
}

func (w *world) stationConn(id string) *conn {
	w.hub.mu.Lock()
	defer w.hub.mu.Unlock()
	return w.hub.rooms[id].station
}

func (w *world) eventually(ok func() bool) {
	w.t.Helper()
	for deadline := time.Now().Add(8 * time.Second); !ok(); time.Sleep(2 * time.Millisecond) {
		if time.Now().After(deadline) {
			w.t.Fatalf("never happened; logs:\n%s", strings.TrimSpace(w.logs.String()))
		}
	}
}
