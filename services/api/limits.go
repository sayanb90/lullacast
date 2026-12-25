package main

import (
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"time"

	"golang.org/x/time/rate"
)

// Setting up a call takes bursts of a few tens of KB and then almost nothing,
// so each limit is a generous burst with a slow refill.
const (
	// The same limit the phones use between themselves on Wi-Fi.
	maxFrame     = 64 << 10
	maxHandshake = 1 << 10

	messageBurst = 200
	messageRate  = 5 // per second

	// 512 bytes a second is 4 kbit/s. The thinnest usable speech codec needs 6.
	byteBurst = 128 << 10
	byteRate  = 512

	// A network address is shared by a household, and on mobile data by many.
	addressByteBurst    = 2 << 20
	addressByteRate     = 2 << 10
	addressConnectBurst = 60
	addressConnectRate  = 0.5
	addressRelayBurst   = 10
	addressRelayRate    = 10.0 / 3600

	// By then every limiter above has refilled, so forgetting one changes nothing.
	forgetAddressAfter = time.Hour
	maxAddresses       = 20_000
)

// address is what one network address has used. It is held in memory only and
// never logged.
type address struct {
	connections int
	lastUsed    time.Time
	connects    *rate.Limiter
	bytes       *rate.Limiter
	relays      *rate.Limiter
}

type addresses struct {
	maxTotal, maxEach int

	mu    sync.Mutex
	total int
	all   map[netip.Prefix]*address
}

// admit counts a new connection, or returns nil if it is one too many.
// Every admitted connection must be released.
func (a *addresses) admit(from netip.Prefix, now time.Time) *address {
	a.mu.Lock()
	defer a.mu.Unlock()
	if a.total >= a.maxTotal {
		return nil
	}
	used := a.all[from]
	if used == nil {
		if len(a.all) >= maxAddresses {
			return nil
		}
		used = &address{
			connects: rate.NewLimiter(addressConnectRate, addressConnectBurst),
			bytes:    rate.NewLimiter(addressByteRate, addressByteBurst),
			relays:   rate.NewLimiter(addressRelayRate, addressRelayBurst),
		}
		a.all[from] = used
	}
	used.lastUsed = now
	if used.connections >= a.maxEach || !used.connects.AllowN(now, 1) {
		return nil
	}
	used.connections++
	a.total++
	return used
}

func (a *addresses) release(used *address, now time.Time) {
	a.mu.Lock()
	defer a.mu.Unlock()
	used.connections--
	used.lastUsed = now
	a.total--
}

func (a *addresses) forgetIdle(now time.Time) {
	a.mu.Lock()
	defer a.mu.Unlock()
	for from, used := range a.all {
		if used.connections == 0 && now.Sub(used.lastUsed) >= forgetAddressAfter {
			delete(a.all, from)
		}
	}
}

// clientAddress groups IPv6 by /64, because one household owns a whole /64.
func clientAddress(r *http.Request, trustProxy bool) netip.Prefix {
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	ip, _ := netip.ParseAddr(host)
	if trustProxy {
		// Only the last entry was written by our own proxy. Anything before it
		// is whatever the client claimed.
		if all := r.Header.Values("X-Forwarded-For"); len(all) > 0 {
			last := all[len(all)-1]
			last = strings.TrimSpace(last[strings.LastIndexByte(last, ',')+1:])
			if forwarded, err := netip.ParseAddr(last); err == nil {
				ip = forwarded
			}
		}
	}
	ip = ip.Unmap().WithZone("")
	bits := 32
	if ip.Is6() {
		bits = 64
	}
	prefix, _ := ip.Prefix(bits)
	return prefix
}
