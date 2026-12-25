package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"sync"
	"time"
)

// RelayProvider issues short-lived access to a relay run by somebody else. It
// returns the iceServers list exactly as WebRTC expects it.
type RelayProvider interface {
	Issue(ctx context.Context, ttl time.Duration) (json.RawMessage, error)
}

var (
	errCapReached = errors.New("monthly relay cap reached")
	// errNotIssued wraps a clear refusal, so the attempt can be handed back.
	errNotIssued = errors.New("the relay provider refused")
)

// cappedRelay stops issuing at a monthly number of credentials. The count is
// written to a file before each one is issued, so neither a crash nor a
// restart can exceed the cap.
type cappedRelay struct {
	provider RelayProvider
	ttl      time.Duration
	cap      int
	path     string
	now      func() time.Time

	mu    sync.Mutex
	count relayCount
}

type relayCount struct {
	Month  string `json:"month"`
	Issued int    `json:"issued"`
}

func newCappedRelay(provider RelayProvider, ttl time.Duration, cap int, path string, now func() time.Time) (*cappedRelay, error) {
	r := &cappedRelay{provider: provider, ttl: ttl, cap: cap, path: path, now: now}
	data, err := os.ReadFile(path)
	if err == nil {
		err = json.Unmarshal(data, &r.count)
	} else if errors.Is(err, fs.ErrNotExist) {
		err = nil
	}
	if err != nil {
		// Starting again from zero could spend the cap twice.
		return nil, fmt.Errorf("cannot read the relay count: %w", err)
	}
	// Find out now, not at night, that the file cannot be written.
	return r, r.save(r.count)
}

func (r *cappedRelay) issue(ctx context.Context) (json.RawMessage, error) {
	month, err := r.reserve()
	if err != nil {
		return nil, err
	}
	servers, err := r.provider.Issue(ctx, r.ttl)
	if errors.Is(err, errNotIssued) {
		r.handBack(month)
	}
	return servers, err
}

func (r *cappedRelay) reserve() (string, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	next := r.count
	// Only forwards: a clock that jumps back must not give a fresh allowance.
	if month := r.now().UTC().Format("2006-01"); month > next.Month {
		next = relayCount{Month: month}
	}
	if next.Issued >= r.cap {
		return "", errCapReached
	}
	next.Issued++
	if err := r.save(next); err != nil {
		return "", err
	}
	r.count = next
	return next.Month, nil
}

func (r *cappedRelay) handBack(month string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.count.Month != month {
		return
	}
	next := r.count
	next.Issued--
	if r.save(next) == nil {
		r.count = next
	}
}

func (r *cappedRelay) save(count relayCount) error {
	f, err := os.CreateTemp(filepath.Dir(r.path), ".relay-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name()) // Does nothing once renamed.
	_, err = f.Write(encode(count))
	if err == nil {
		err = f.Sync()
	}
	if closeErr := f.Close(); err == nil {
		err = closeErr
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), r.path)
}

// cloudflare is https://developers.cloudflare.com/realtime/turn/generate-credentials/
type cloudflare struct {
	base  string
	keyID string
	token string
	http  *http.Client
}

const cloudflareBase = "https://rtc.live.cloudflare.com"

func (c cloudflare) Issue(ctx context.Context, ttl time.Duration) (json.RawMessage, error) {
	body := encode(map[string]int{"ttl": int(ttl.Seconds())})
	endpoint := c.base + "/v1/turn/keys/" + url.PathEscape(c.keyID) + "/credentials/generate-ice-servers"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Authorization", "Bearer "+c.token)
	req.Header.Set("Content-Type", "application/json")
	res, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer res.Body.Close()
	if res.StatusCode >= 400 && res.StatusCode < 500 {
		return nil, fmt.Errorf("%w: status %d", errNotIssued, res.StatusCode)
	}
	if res.StatusCode != http.StatusCreated && res.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("status %d", res.StatusCode)
	}
	var answer struct {
		ICEServers []json.RawMessage `json:"iceServers"`
	}
	if err := json.NewDecoder(io.LimitReader(res.Body, 16<<10)).Decode(&answer); err != nil {
		return nil, err
	}
	if len(answer.ICEServers) == 0 {
		return nil, errors.New("no ICE servers in the answer")
	}
	return json.Marshal(answer.ICEServers)
}
