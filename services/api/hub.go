package main

import (
	"crypto/ed25519"
	"log/slog"
	"strconv"
	"sync"
	"time"

	"github.com/coder/websocket"
)

const (
	maxCaregivers = 3
	beatEvery     = 10 * time.Second
)

// Reporter is told when a Station that did not say goodbye stops sending its
// heartbeat. Push alerts will implement it.
type Reporter interface {
	// StationLost is called once each time the heartbeat stops. It must return
	// quickly and must not log the id.
	StationLost(stationID string, lastBeat time.Time)
}

// logReporter stands in until push alerts exist.
type logReporter struct{ log *slog.Logger }

func (r logReporter) StationLost(string, time.Time) { r.log.Warn("station heartbeat stopped") }

// room is one Station and its Caregivers. It outlives the Station's connection
// until the Station is back, says goodbye, or is reported lost.
type room struct {
	id         string
	join       ed25519.PublicKey
	station    *conn // nil while disconnected
	caregivers map[uint64]*conn
	lastJoined uint64
	lastBeat   time.Time
	lost       bool
}

type hub struct {
	lostAfter time.Duration
	reporter  Reporter
	now       func() time.Time

	mu    sync.Mutex
	rooms map[string]*room
}

// openStation gives a proven Station its room. A second connection with the
// same key is the same phone reconnecting, so it replaces the first.
func (h *hub) openStation(c *conn, id string, join ed25519.PublicKey) {
	h.mu.Lock()
	defer h.mu.Unlock()
	r := h.rooms[id]
	if r == nil {
		r = &room{id: id, caregivers: map[uint64]*conn{}}
		h.rooms[id] = r
	} else if r.station != nil {
		r.station.close(closeReplaced, "replaced")
	}
	h.closeCaregivers(r)
	r.station, r.join, r.lastBeat, r.lost = c, join, h.now(), false
	c.room, c.channel = r, 0
	c.send(encode(readyMessage{Type: "ready", Beat: int(beatEvery.Seconds())}))
}

// joinKey returns the key a Caregiver must prove it holds, and the Station
// connection that key belongs to.
func (h *hub) joinKey(id string) (ed25519.PublicKey, *conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if r := h.rooms[id]; r != nil && r.station != nil {
		return r.join, r.station
	}
	return nil, nil
}

// addCaregiver returns false, having closed c, if there is no place for it.
func (h *hub) addCaregiver(c *conn, id string, provedTo *conn) bool {
	h.mu.Lock()
	defer h.mu.Unlock()
	r := h.rooms[id]
	if r == nil || r.station != provedTo {
		c.close(closeOffline, "station offline")
		return false
	}
	if len(r.caregivers) >= maxCaregivers && !h.dropQuietest(r) {
		c.close(closeFull, "full")
		return false
	}
	// Never reuse a channel number: a late frame for the last Caregiver would
	// reach the new one and fail its signature check.
	r.lastJoined++
	c.room, c.channel = r, r.lastJoined
	r.caregivers[c.channel] = c
	c.send(encode(readyMessage{Type: "ready", Beat: int(beatEvery.Seconds())}))
	r.station.send(encode(channelMessage{Type: "joined", Channel: c.channel}))
	return true
}

// dropQuietest frees the place of a Caregiver that has missed two beats. That
// is usually the same phone, coming back after it changed networks.
func (h *hub) dropQuietest(r *room) bool {
	now := h.now()
	var quietest *conn
	for _, c := range r.caregivers {
		if quietest == nil || c.silentFor(now) > quietest.silentFor(now) {
			quietest = c
		}
	}
	if quietest.silentFor(now) < 2*beatEvery {
		return false
	}
	h.removeLocked(quietest)
	quietest.close(closeSilent, "silent")
	return true
}

func (h *hub) beat(c *conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if c.room.station == c {
		c.room.lastBeat, c.room.lost = h.now(), false
	}
}

// forward passes a frame on without looking inside it. A frame for a phone
// that has just left is dropped.
func (h *hub) forward(from *conn, channel uint64, payload []byte) {
	h.mu.Lock()
	defer h.mu.Unlock()
	r := from.room
	to, as := r.station, from.channel
	if from.isStation() {
		if r.station != from {
			return
		}
		to, as = r.caregivers[channel], 0
	} else if r.caregivers[from.channel] != from {
		return
	}
	if to != nil {
		message := strconv.AppendUint(make([]byte, 0, len(payload)+21), as, 10)
		to.send(append(append(message, ':'), payload...))
	}
}

// drop is the Station turning one Caregiver away.
func (h *hub) drop(station *conn, channel uint64) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if station.room.station != station {
		return
	}
	if c := station.room.caregivers[channel]; c != nil {
		h.removeLocked(c)
		c.close(closeDropped, "dropped by station")
	}
}

// goodbye is a Station stopping on purpose: nobody should be alarmed.
func (h *hub) goodbye(station *conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if r := station.room; r.station == station {
		h.closeCaregivers(r)
		delete(h.rooms, r.id)
	}
}

func (h *hub) remove(c *conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.removeLocked(c)
}

func (h *hub) removeLocked(c *conn) {
	r := c.room
	if c.isStation() {
		if r.station == c {
			r.station = nil
			h.closeCaregivers(r)
		}
		return
	}
	if r.caregivers[c.channel] == c {
		delete(r.caregivers, c.channel)
		if r.station != nil {
			r.station.send(encode(channelMessage{Type: "left", Channel: c.channel}))
		}
	}
}

func (h *hub) closeCaregivers(r *room) {
	for _, c := range r.caregivers {
		c.close(closeStationGone, "station gone")
	}
	clear(r.caregivers)
}

// sweep closes connections that have gone silent and reports Stations whose
// heartbeat stopped. A Station that is still connected but no longer beating
// is reported too: that is a phone whose microphone went dead.
func (h *hub) sweep() {
	type loss struct {
		id       string
		lastBeat time.Time
	}
	var losses []loss
	now := h.now()

	h.mu.Lock()
	for id, r := range h.rooms {
		for _, c := range r.caregivers {
			if c.silentFor(now) >= h.lostAfter {
				h.removeLocked(c)
				c.close(closeSilent, "silent")
			}
		}
		if c := r.station; c != nil && c.silentFor(now) >= h.lostAfter {
			h.removeLocked(c)
			c.close(closeSilent, "silent")
		}
		if !r.lost && now.Sub(r.lastBeat) >= h.lostAfter {
			r.lost = true
			losses = append(losses, loss{id, r.lastBeat})
		}
		if r.lost && r.station == nil {
			delete(h.rooms, id)
		}
	}
	h.mu.Unlock()

	for _, l := range losses {
		h.reporter.StationLost(l.id, l.lastBeat)
	}
}

func (h *hub) shutDown() {
	h.mu.Lock()
	defer h.mu.Unlock()
	for _, r := range h.rooms {
		for _, c := range r.caregivers {
			c.close(websocket.StatusGoingAway, "restarting")
		}
		if r.station != nil {
			r.station.close(websocket.StatusGoingAway, "restarting")
		}
	}
	clear(h.rooms)
}
