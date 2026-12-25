package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"net/netip"
	"runtime/debug"
	"strconv"
	"sync/atomic"
	"time"
	"unicode/utf8"

	"github.com/coder/websocket"
	"golang.org/x/time/rate"

	"github.com/sayanb90/lullacast/services/api/internal/claim"
)

const (
	handshakeTimeout = 10 * time.Second
	relayTimeout     = 10 * time.Second
	// Room for the channel number in front of a full-size frame.
	maxPrefix = 21
)

// What the server and a phone say to each other. Phones run different app
// versions: add optional fields or new types, never change an existing one.
type (
	challengeMessage struct {
		Type  string `json:"type"`
		Nonce string `json:"nonce"`
	}
	proofMessage struct {
		Type      string `json:"type"`
		Key       string `json:"key"`
		Join      string `json:"join"`
		Station   string `json:"station"`
		Signature string `json:"sig"`
	}
	readyMessage struct {
		Type string `json:"type"`
		Beat int    `json:"beat"`
	}
	channelMessage struct {
		Type    string `json:"type"`
		Channel uint64 `json:"channel"`
	}
	relayMessage struct {
		Type       string          `json:"type"`
		ICEServers json.RawMessage `json:"iceServers,omitempty"`
		TTL        int             `json:"ttl,omitempty"`
		Error      string          `json:"error,omitempty"`
	}
)

func encode(message any) []byte {
	b, err := json.Marshal(message)
	if err != nil {
		panic("message cannot be encoded")
	}
	return b
}

type server struct {
	log        *slog.Logger
	hub        *hub
	addresses  *addresses
	relay      *cappedRelay // nil when no relay is configured
	trustProxy bool
	now        func() time.Time
	lastNumber atomic.Uint64
}

func newServer(cfg config, log *slog.Logger, reporter Reporter, relay *cappedRelay, now func() time.Time) *server {
	return &server{
		log:        log,
		hub:        &hub{lostAfter: cfg.lostAfter, reporter: reporter, now: now, rooms: map[string]*room{}},
		addresses:  &addresses{maxTotal: cfg.maxConnections, maxEach: cfg.maxPerAddress, all: map[netip.Prefix]*address{}},
		relay:      relay,
		trustProxy: cfg.trustProxy,
		now:        now,
	}
}

func (s *server) handler() http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) { w.Write([]byte("ok\n")) })
	mux.HandleFunc("GET /v1/link", s.link)
	return mux
}

func (s *server) sweepUntil(ctx context.Context) {
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			s.hub.sweep()
			s.addresses.forgetIdle(s.now())
		}
	}
}

func (s *server) link(w http.ResponseWriter, r *http.Request) {
	defer func() {
		// net/http would log the caller's address. The panic value is left out
		// because it can quote a message.
		if recover() != nil {
			s.log.Error("panic", "stack", string(debug.Stack()))
		}
	}()
	from := s.addresses.admit(clientAddress(r, s.trustProxy), s.now())
	if from == nil {
		s.log.Warn("connection refused", "why", "too many")
		http.Error(w, "too many connections", http.StatusTooManyRequests)
		return
	}
	defer func() { s.addresses.release(from, s.now()) }()

	ws, err := websocket.Accept(w, r, nil)
	if err != nil {
		return // Accept has already answered.
	}
	c := &conn{
		ws:       ws,
		number:   s.lastNumber.Add(1),
		from:     from,
		messages: rate.NewLimiter(messageRate, messageBurst),
		bytes:    rate.NewLimiter(byteRate, byteBurst),
	}
	defer c.close(websocket.StatusNormalClosure, "")
	if !s.shakeHands(c) {
		return
	}
	defer s.hub.remove(c)
	role := "caregiver"
	if c.isStation() {
		role = "station"
	}
	s.log.Info("joined", "conn", c.number, "role", role)
	why := s.read(c)
	s.log.Info("left", "conn", c.number, "role", role, "why", why)
}

// shakeHands gives the phone a fresh nonce to sign, so a recorded proof is
// worth nothing.
func (s *server) shakeHands(c *conn) bool {
	c.ws.SetReadLimit(maxHandshake)
	c.hear(s.now())
	random := make([]byte, 32)
	rand.Read(random)
	nonce := claim.Encoding.EncodeToString(random)
	c.send(encode(challengeMessage{Type: "challenge", Nonce: nonce}))

	ctx, cancel := context.WithTimeout(context.Background(), handshakeTimeout)
	defer cancel()
	kind, data, err := c.ws.Read(ctx)
	if err != nil {
		return false
	}
	var proof proofMessage
	if kind != websocket.MessageText || json.Unmarshal(data, &proof) != nil {
		c.close(closeBadMessage, "bad message")
		return false
	}
	// A field that does not decode comes out the wrong length and fails below.
	key, _ := claim.Encoding.DecodeString(proof.Key)
	join, _ := claim.Encoding.DecodeString(proof.Join)
	sig, _ := claim.Encoding.DecodeString(proof.Signature)

	c.hear(s.now())
	c.ws.SetReadLimit(maxFrame + maxPrefix)
	switch proof.Type {
	case "station":
		if claim.VerifyStation(key, nonce, join, sig) {
			s.hub.openStation(c, claim.StationID(key), join)
			return true
		}
	case "caregiver":
		join, station := s.hub.joinKey(proof.Station)
		if station == nil {
			c.close(closeOffline, "station offline")
			return false
		}
		if claim.VerifyCaregiver(join, nonce, proof.Station, sig) {
			return s.hub.addCaregiver(c, proof.Station, station)
		}
	default:
		c.close(closeBadMessage, "bad message")
		return false
	}
	s.log.Warn("proof refused", "conn", c.number)
	c.close(closeBadProof, "bad proof")
	return false
}

// read returns a fixed word for the log. Error texts can hold addresses.
func (s *server) read(c *conn) string {
	for {
		kind, data, err := c.ws.Read(context.Background())
		if errors.Is(err, websocket.ErrMessageTooBig) {
			return "frame too big"
		}
		if err != nil || c.isClosing() {
			return "closed"
		}
		now := s.now()
		c.hear(now)
		if !c.messages.AllowN(now, 1) || !c.bytes.AllowN(now, len(data)) || !c.from.bytes.AllowN(now, len(data)) {
			c.close(closeTooFast, "too fast")
			return "too fast"
		}
		if kind != websocket.MessageText || !utf8.Valid(data) || !s.handle(c, data) {
			c.close(closeBadMessage, "bad message")
			return "bad message"
		}
		if c.isClosing() {
			return "closed"
		}
	}
}

// handle returns false if the message breaks the protocol.
func (s *server) handle(c *conn, data []byte) bool {
	if !bytes.HasPrefix(data, []byte("{")) {
		prefix, payload, found := bytes.Cut(data, []byte(":"))
		if !found {
			return false
		}
		channel, err := strconv.ParseUint(string(prefix), 10, 64)
		if err != nil || c.isStation() == (channel == 0) {
			return false
		}
		if len(payload) > maxFrame {
			c.close(websocket.StatusMessageTooBig, "frame too big")
			return true
		}
		s.hub.forward(c, channel, payload)
		return true
	}

	var message channelMessage
	if json.Unmarshal(data, &message) != nil {
		return false
	}
	switch message.Type {
	case "beat":
		if c.isStation() {
			s.hub.beat(c)
		}
	case "drop":
		if c.isStation() {
			s.hub.drop(c, message.Channel)
		}
	case "bye":
		if c.isStation() {
			s.hub.goodbye(c)
		}
		c.close(websocket.StatusNormalClosure, "")
	case "relay":
		// Asked for in the background, so that beats are still read meanwhile.
		if c.relaying.CompareAndSwap(false, true) {
			go func() {
				defer c.relaying.Store(false)
				c.send(encode(s.relayAccess(c)))
			}()
		}
	}
	// A type this version does not know comes from a newer app. Ignore it.
	return true
}

func (s *server) relayAccess(c *conn) relayMessage {
	answer := relayMessage{Type: "relay"}
	switch {
	case s.relay == nil:
		answer.Error = "off"
		return answer
	case !c.from.relays.AllowN(s.now(), 1):
		answer.Error = "too-fast"
		return answer
	}
	ctx, cancel := context.WithTimeout(context.Background(), relayTimeout)
	defer cancel()
	servers, err := s.relay.issue(ctx)
	switch {
	case errors.Is(err, errCapReached):
		s.log.Warn("relay refused", "why", "monthly cap reached")
		answer.Error = "cap"
	case err != nil:
		// The error can hold the key id and addresses.
		s.log.Error("relay refused", "why", "provider or state file failed")
		answer.Error = "unavailable"
	default:
		answer.ICEServers, answer.TTL = servers, int(s.relay.ttl.Seconds())
	}
	return answer
}
