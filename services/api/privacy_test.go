package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"net"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/sayanb90/lullacast/services/api/internal/claim"
)

// Goes through every path that logs, with recognisable values, and looks for
// them in everything the server wrote.
func TestLogsHoldNothingPrivate(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	s.read()
	c.send("0:private-body")
	s.expect("1:private-body")
	for range 3 { // Two granted, one over the cap.
		s.send(`{"type":"relay"}`)
		s.read()
	}
	w.clock.advance(31 * 24 * time.Hour)
	w.fake.err = errors.New("dial tcp 198.51.100.7: provider-detail")
	w.beat(s, w.stationConn(p.id))
	s.send(`{"type":"relay"}`)
	s.expect(`{"type":"relay","error":"unavailable"}`)

	var proofs []string
	for _, bad := range []string{"0:\xffprivate-body", "{private-body", "0:" + strings.Repeat("private-body", 10_000)} {
		c := w.dial()
		proof := caregiverProof(p.join, p.id, c.nonce)
		proofs = append(proofs, c.nonce, strings.Split(proof, `"sig":"`)[1][:20])
		c.send(proof)
		c.expect(ready)
		c.send(bad)
		w.eventually(func() bool { return strings.Count(w.logs.String(), `"msg":"left"`) >= len(proofs)/2 })
	}
	x := w.dial()
	x.send(stationProof(p.key, p.join, "wrong-nonce"))
	x.expectClose(closeBadProof)

	// net/http writes its own lines, with addresses in them.
	raw, err := net.Dial("tcp", strings.TrimPrefix(w.url, "http://"))
	if err != nil {
		t.Fatal(err)
	}
	raw.Write([]byte("private-body\r\n\r\n"))
	raw.Close()
	newHTTPServer(config{}, w.log, nil).ErrorLog.Printf("http: panic serving %s: private-body", phoneAddress)

	w.addresses.maxTotal = 0
	if _, _, err := websocket.Dial(t.Context(), w.url+"/v1/link", nil); err == nil {
		t.Fatal("admitted")
	}
	s.ws.CloseNow()
	w.eventually(func() bool { return w.stationConn(p.id) == nil })
	w.clock.advance(time.Hour)
	w.hub.sweep()
	logReporter{w.log}.StationLost(p.id, w.clock.now())

	logs := w.logs.String()
	for _, expected := range []string{"joined", "left", "proof refused", "frame too big", "bad message", "monthly cap", "provider or state", "too many", "http server error", "heartbeat stopped"} {
		if !strings.Contains(logs, expected) {
			t.Errorf("the test never reached %q", expected)
		}
	}
	join := claim.Encoding.EncodeToString(p.join.Public().(ed25519.PublicKey))
	private := append(proofs, p.id, join, "private-body", phoneAddress, "127.0.0.1", "198.51.100", "provider-detail",
		"relay-user", "relay-password", "relay.example", "X-Forwarded-For",
		hex.EncodeToString(p.secret), base64.URLEncoding.EncodeToString(p.secret), claim.Encoding.EncodeToString(p.secret))
	for _, value := range private {
		if strings.Contains(logs, value) {
			t.Errorf("the log holds %q", value)
		}
	}
	if t.Failed() {
		t.Log(logs)
	}
}
