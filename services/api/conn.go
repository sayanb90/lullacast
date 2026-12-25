package main

import (
	"context"
	"sync"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"
	"golang.org/x/time/rate"
)

// Why the server closed a connection. The app decides what to do from the
// code, so never change the meaning of one.
const (
	closeBadMessage  websocket.StatusCode = 4400
	closeBadProof    websocket.StatusCode = 4401
	closeFull        websocket.StatusCode = 4403
	closeOffline     websocket.StatusCode = 4404
	closeSilent      websocket.StatusCode = 4408
	closeReplaced    websocket.StatusCode = 4409
	closeStationGone websocket.StatusCode = 4410
	closeDropped     websocket.StatusCode = 4411
	closeTooFast     websocket.StatusCode = 4429
	closeTooSlow     websocket.StatusCode = 4430
)

const (
	writeTimeout = 10 * time.Second
	maxQueued    = 256 << 10
)

// conn is one phone's WebSocket. Sending never blocks, so one phone with a bad
// network cannot hold up another.
type conn struct {
	ws       *websocket.Conn
	number   uint64 // for logs: says nothing about who it is
	from     *address
	messages *rate.Limiter
	bytes    *rate.Limiter
	heard    atomic.Int64 // Unix nanoseconds
	relaying atomic.Bool

	mu      sync.Mutex
	queue   [][]byte
	queued  int
	writing bool
	closing bool
	code    websocket.StatusCode
	reason  string

	// Set by the hub once the phone has proved itself, before anything reads them.
	room    *room
	channel uint64 // 0 for the Station
}

func (c *conn) hear(now time.Time) { c.heard.Store(now.UnixNano()) }

func (c *conn) silentFor(now time.Time) time.Duration {
	return time.Duration(now.UnixNano() - c.heard.Load())
}

func (c *conn) isStation() bool { return c.channel == 0 }

func (c *conn) send(message []byte) {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.closing {
		return
	}
	if c.queued+len(message) > maxQueued {
		// Dropping one frame would break the phones' own frame counter, so the
		// whole link has to start again.
		c.queue, c.queued = nil, 0
		c.closeLocked(closeTooSlow, "not reading")
		return
	}
	c.queue = append(c.queue, message)
	c.queued += len(message)
	c.startWriting()
}

// close sends what is already queued, then closes. Only the first call counts.
func (c *conn) close(code websocket.StatusCode, reason string) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.closeLocked(code, reason)
}

func (c *conn) closeLocked(code websocket.StatusCode, reason string) {
	if c.closing {
		return
	}
	c.closing, c.code, c.reason = true, code, reason
	c.startWriting()
}

func (c *conn) isClosing() bool {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.closing
}

// startWriting runs a goroutine only while there is something to write, so an
// idle phone costs one goroutine, not two.
func (c *conn) startWriting() {
	if !c.writing {
		c.writing = true
		go c.write()
	}
}

func (c *conn) write() {
	for {
		c.mu.Lock()
		if len(c.queue) == 0 {
			c.queue = nil
			if c.closing {
				// writing stays true: nothing may be written after this.
				code, reason := c.code, c.reason
				c.mu.Unlock()
				c.ws.Close(code, reason)
				return
			}
			c.writing = false
			c.mu.Unlock()
			return
		}
		message := c.queue[0]
		c.queue = c.queue[1:]
		c.queued -= len(message)
		c.mu.Unlock()

		ctx, cancel := context.WithTimeout(context.Background(), writeTimeout)
		err := c.ws.Write(ctx, websocket.MessageText, message)
		cancel()
		if err != nil {
			c.mu.Lock()
			c.queue, c.queued, c.closing = nil, 0, true
			c.mu.Unlock()
			c.ws.CloseNow()
			return
		}
	}
}
