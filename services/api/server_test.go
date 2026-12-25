package main

import (
	"context"
	"fmt"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func TestStationAndThreeCaregiversExchangeFrames(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s := w.station(p)
	var caregivers []*phone
	for i := 1; i <= 3; i++ {
		caregivers = append(caregivers, w.caregiver(p))
		s.expect(fmt.Sprintf(`{"type":"joined","channel":%d}`, i))
	}
	// The payload must arrive byte for byte: the phones signed it.
	const signed = `{"n":0,"m":"ab","b":"{\"t\":\"hello\",\"b\":{\"name\":\"Zoë: 1\"}}"}`
	for i, c := range caregivers {
		c.send("0:" + signed)
		s.expect(fmt.Sprintf("%d:%s", i+1, signed))
		s.send(fmt.Sprintf("%d:to %d", i+1, i+1))
		c.expect(fmt.Sprintf("0:to %d", i+1))
	}

	fourth := w.dial()
	fourth.send(caregiverProof(p.join, p.id, fourth.nonce))
	fourth.expectClose(closeFull)

	caregivers[1].ws.CloseNow()
	s.expect(`{"type":"left","channel":2}`)
	w.caregiver(p)
	s.expect(`{"type":"joined","channel":4}`) // Never 2 again.
}

func TestAReturningCaregiverTakesTheSilentPlace(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s := w.station(p)
	first := w.caregiver(p)
	s.read()
	w.clock.advance(25 * time.Second)
	w.beat(s, w.stationConn(p.id))
	for range 2 {
		w.caregiver(p)
		s.read()
	}
	w.caregiver(p)
	s.expect(`{"type":"left","channel":1}`)
	s.expect(`{"type":"joined","channel":4}`)
	first.expectClose(closeSilent)
}

func TestStationsAreSeparate(t *testing.T) {
	w := newWorld(t)
	a, b := newPair(t, 1), newPair(t, 2)
	sa, sb := w.station(a), w.station(b)
	ca, cb := w.caregiver(a), w.caregiver(b)
	sa.read()
	sb.read()
	ca.send("0:for a")
	cb.send("0:for b")
	sa.expect("1:for a")
	sb.expect("1:for b")

	// Knowing another Station's id is not enough to join it.
	c := w.dial()
	c.send(caregiverProof(a.join, b.id, c.nonce))
	c.expectClose(closeBadProof)
}

func TestAStrangerCannotTakeOverAStation(t *testing.T) {
	w := newWorld(t)
	p, stranger := newPair(t, 1), newPair(t, 2)
	s := w.station(p)
	recorded := stationProof(p.key, p.join, s.nonce)

	try := func(name, proof string) {
		t.Run(name, func(t *testing.T) {
			x := w.dial()
			x.send(strings.ReplaceAll(proof, "NONCE", x.nonce))
			x.expectClose(closeBadProof)
		})
	}
	try("replaying a recorded proof", recorded)
	try("with nothing", `{"type":"station"}`)
	x := w.dial()
	// The real key with the stranger's signature.
	forged := stationProof(stranger.key, p.join, x.nonce)
	real, fake := strings.Split(recorded, `"`)[7], strings.Split(forged, `"`)[7]
	x.send(strings.Replace(forged, fake, real, 1))
	x.expectClose(closeBadProof)

	// A Caregiver holds the pairing secret and so the join key. Even that does
	// not give it the Station's id: it only gets a room of its own.
	w.station(pair{key: p.join, join: p.join})
	c := w.caregiver(p)
	s.expect(`{"type":"joined","channel":1}`)
	c.send("0:still here")
	s.expect("1:still here")
}

func TestTheSameStationReplacesItsOldConnection(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	old := w.station(p)
	c := w.caregiver(p)
	s := w.station(p)
	old.expectClose(closeReplaced)
	c.expectClose(closeStationGone)
	w.caregiver(p)
	s.read()
	s.send("2:hello")
	if w.losses.count() != 0 {
		t.Fatal("a reconnecting Station was reported lost")
	}
}

func TestOfflineStation(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	c := w.dial()
	c.send(caregiverProof(p.join, p.id, c.nonce))
	c.expectClose(closeOffline)
}

func TestStationCanDropACaregiver(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	s.read()
	s.send("1:rejected")
	s.send(`{"type":"drop","channel":1}`)
	c.expect("0:rejected") // Delivered before the close.
	c.expectClose(closeDropped)
}

func TestUnknownMessagesAreIgnored(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	s.read()
	c.send(`{"type":"from a newer app","extra":[1]}`)
	c.send(`{"type":"drop","channel":1}`) // Only a Station may.
	c.send("0:still here")
	s.expect("1:still here")
}

func TestFrameSizeLimit(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	s.read()
	largest := strings.Repeat("x", 64<<10)
	c.send("0:" + largest)
	s.expect("1:" + largest)

	c = w.caregiver(p) // Two such frames on one connection are also too fast.
	s.read()
	c.send("0:" + largest + "x")
	c.expectClose(websocket.StatusMessageTooBig)
	s.expect(`{"type":"left","channel":2}`)

	c = w.caregiver(p)
	c.send("0:" + strings.Repeat("x", 200<<10))
	c.expectClose(websocket.StatusMessageTooBig)
}

func TestWrongMessagesCloseTheConnection(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	w.station(p)
	for _, bad := range []string{"no channel", "1:not my channel", "-1:x", "{not json", "0:\xff"} {
		c := w.caregiver(p)
		c.send(bad)
		c.expectClose(closeBadMessage)
	}
	c := w.caregiver(p)
	c.ws.Write(t.Context(), websocket.MessageBinary, []byte("0:media"))
	c.expectClose(closeBadMessage)
}

// Tries to stream as fast as the server allows, for ten minutes of its clock.
func TestTooSlowForMedia(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	s.read()
	c.send("0:" + strings.Repeat("x", 60<<10))
	s.read()

	// 6 kbit/s, the thinnest usable speech: 750 bytes a second.
	accepted := 0
	for range 600 {
		w.clock.advance(time.Second)
		if err := c.ws.Write(t.Context(), websocket.MessageText, []byte("0:"+strings.Repeat("x", 748))); err != nil {
			break
		}
		accepted++
		// Wait for it to be handled, or the clock runs ahead of the server.
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		_, data, err := s.ws.Read(ctx)
		cancel()
		if err != nil {
			t.Fatal(err)
		}
		if strings.HasPrefix(string(data), "{") {
			break
		}
	}
	if accepted == 600 {
		t.Fatal("ten minutes of audio got through")
	}
	c.expectClose(closeTooFast)
}

func TestMessageRate(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	w.station(p)
	c := w.caregiver(p)
	for range messageBurst + 1 {
		c.send(`{"type":"beat"}`)
	}
	c.expectClose(closeTooFast)
}

func TestConnectionLimits(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	dial := func(forwardedFor string) int {
		ws, res, err := websocket.Dial(t.Context(), w.url+"/v1/link", &websocket.DialOptions{
			HTTPHeader: http.Header{"X-Forwarded-For": {forwardedFor}},
		})
		if err == nil {
			t.Cleanup(func() { ws.CloseNow() })
		}
		return res.StatusCode
	}
	w.station(p)
	for range 19 {
		w.dial()
	}
	// Whatever the client puts in front, our proxy's entry is the last.
	if got := dial("198.51.100.1, " + phoneAddress); got != http.StatusTooManyRequests {
		t.Fatalf("connection 21 from one address: %d", got)
	}
	for i := range 30 {
		if got := dial(fmt.Sprintf("198.51.100.%d", i)); got != http.StatusSwitchingProtocols {
			t.Fatalf("other address: %d", got)
		}
	}
	if got := dial("198.51.100.99"); got != http.StatusTooManyRequests {
		t.Fatalf("connection 51 in total: %d", got)
	}
}

func TestLostStationIsReportedOnce(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s := w.station(p)
	w.clock.advance(40 * time.Second)
	w.beat(s, w.stationConn(p.id))
	w.clock.advance(40 * time.Second)
	w.hub.sweep()
	if w.losses.count() != 0 {
		t.Fatal("reported while beating")
	}
	s.ws.CloseNow() // The phone died: no goodbye.
	w.eventually(func() bool { return w.stationConn(p.id) == nil })
	w.hub.sweep()
	if w.losses.count() != 0 {
		t.Fatal("reported before it had time to reconnect")
	}
	w.clock.advance(5 * time.Second)
	w.hub.sweep()
	w.hub.sweep()
	if w.losses.count() != 1 || w.losses.ids[0] != p.id {
		t.Fatalf("reported %v, want one", w.losses.ids)
	}
	if w.room(p.id) != nil {
		t.Fatal("a lost Station is still held in memory")
	}
}

// Its connection is alive and it talks, but its microphone is dead, so it does
// not beat. Another beat makes a second stop worth reporting.
func TestConnectedStationThatStopsBeatingIsReported(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s := w.station(p)
	c := w.caregiver(p)
	s.read()
	for want := 1; want <= 2; want++ {
		w.clock.advance(45 * time.Second)
		s.send("1:status")
		c.send("0:x")
		c.expect("0:status")
		s.expect("1:x")
		w.hub.sweep()
		w.hub.sweep()
		if w.losses.count() != want {
			t.Fatalf("reported %d times, want %d", w.losses.count(), want)
		}
		w.clock.advance(time.Second)
		w.beat(s, w.stationConn(p.id))
	}
	s.send("1:still connected")
	c.expect("0:still connected")
}

func TestSilentConnectionsAreClosed(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	w.clock.advance(45 * time.Second)
	w.hub.sweep()
	s.expectClose(closeSilent)
	// Either it was swept first or its Station was.
	ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
	defer cancel()
	if _, _, err := c.ws.Read(ctx); websocket.CloseStatus(err) != closeSilent {
		t.Fatal(err)
	}
	if w.losses.count() != 1 {
		t.Fatal("not reported")
	}
}

func TestGoodbyeAlarmsNobody(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s, c := w.station(p), w.caregiver(p)
	s.send(`{"type":"bye"}`)
	c.expectClose(closeStationGone)
	w.clock.advance(time.Hour)
	w.hub.sweep()
	if w.losses.count() != 0 {
		t.Fatal("reported after a goodbye")
	}
}

func TestAPhoneThatStopsReadingHoldsUpNobody(t *testing.T) {
	c := &conn{writing: true} // As if a write were stuck.
	frame := make([]byte, maxFrame)
	for range maxQueued/maxFrame + 1 {
		c.send(frame)
	}
	if !c.closing || c.code != closeTooSlow || c.queue != nil {
		t.Fatal("the queue grew without limit")
	}
}

func TestRestartIsNotALoss(t *testing.T) {
	w := newWorld(t)
	p := newPair(t, 1)
	s := w.station(p)
	w.hub.shutDown()
	s.expectClose(websocket.StatusGoingAway)
	w.clock.advance(time.Hour)
	w.hub.sweep()
	if w.losses.count() != 0 {
		t.Fatal("reported a loss while restarting")
	}
}
