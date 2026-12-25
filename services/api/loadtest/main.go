// Loadtest connects many idle Stations to a server and reports what they cost.
// README.md says how to run it.
package main

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"flag"
	"fmt"
	"log"
	"net"
	"net/http"
	"os/exec"
	"strings"
	"sync/atomic"
	"time"

	"github.com/coder/websocket"

	"github.com/sayanb90/lullacast/services/api/internal/claim"
)

var received, sent, lost atomic.Int64

type countedConn struct{ net.Conn }

func (c countedConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	received.Add(int64(n))
	return n, err
}

func (c countedConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	sent.Add(int64(n))
	return n, err
}

var client = &http.Client{Transport: &http.Transport{
	DialContext: func(ctx context.Context, network, address string) (net.Conn, error) {
		c, err := (&net.Dialer{}).DialContext(ctx, network, address)
		if err != nil {
			return nil, err
		}
		return countedConn{c}, nil
	},
}}

func main() {
	url := flag.String("url", "http://127.0.0.1:8080/v1/link", "the server, started with TRUST_PROXY=true")
	stations := flag.Int("stations", 1000, "how many Stations")
	hold := flag.Duration("hold", time.Minute, "how long to stay connected")
	beat := flag.Duration("beat", 10*time.Second, "time between heartbeats")
	container := flag.String("container", "", "name of the Docker container to measure")
	flag.Parse()

	measure := func(when string) {
		if *container == "" {
			return
		}
		pid := output("docker", "inspect", "-f", "{{.State.Pid}}", *container)
		status := output("grep", "-E", "VmRSS|VmHWM", "/proc/"+pid+"/status")
		// Fields 14 and 15 are processor time, in hundredths of a second.
		ticks := output("cut", "-d ", "-f14,15", "/proc/"+pid+"/stat")
		fmt.Printf("%s: %s; processor time (user, system) %s; container: %s\n", when,
			strings.Join(strings.Fields(status), " "), ticks,
			output("docker", "stats", "--no-stream", "--format", "{{.MemUsage}}, {{.PIDs}} threads", *container))
	}

	ctx, stop := context.WithCancel(context.Background())
	measure("before")
	started := time.Now()
	for i := range *stations {
		if err := connect(ctx, *url, i, *beat); err != nil {
			log.Fatalf("station %d: %v", i, err)
		}
	}
	fmt.Printf("%d stations connected in %s; %d bytes to the server, %d back\n",
		*stations, time.Since(started).Round(time.Millisecond), sent.Load(), received.Load())
	time.Sleep(*beat) // Until every Station beats at its own moment.
	measure("connected")

	sentBefore, receivedBefore := sent.Load(), received.Load()
	time.Sleep(*hold)
	fmt.Printf("over %s: %d bytes to the server, %d back; %d stations lost\n",
		*hold, sent.Load()-sentBefore, received.Load()-receivedBefore, lost.Load())
	measure("after")
	stop()
}

func connect(ctx context.Context, url string, i int, every time.Duration) error {
	ws, _, err := websocket.Dial(ctx, url, &websocket.DialOptions{
		HTTPClient: client,
		// A household each, as they would be in real use.
		HTTPHeader: http.Header{"X-Forwarded-For": {fmt.Sprintf("10.%d.%d.%d", i>>16&255, i>>8&255, i&255)}},
	})
	if err != nil {
		return err
	}
	_, data, err := ws.Read(ctx)
	if err != nil {
		return err
	}
	var challenge struct{ Nonce string }
	if err := json.Unmarshal(data, &challenge); err != nil {
		return err
	}
	public, key, err := ed25519.GenerateKey(nil)
	if err != nil {
		return err
	}
	secret := make([]byte, 32)
	rand.Read(secret)
	join, err := claim.JoinKey(secret)
	if err != nil {
		return err
	}
	joinPublic := join.Public().(ed25519.PublicKey)
	proof, _ := json.Marshal(map[string]string{
		"type": "station",
		"key":  claim.Encoding.EncodeToString(public),
		"join": claim.Encoding.EncodeToString(joinPublic),
		"sig":  claim.Encoding.EncodeToString(claim.SignStation(key, challenge.Nonce, joinPublic)),
	})
	if err := ws.Write(ctx, websocket.MessageText, proof); err != nil {
		return err
	}
	if _, data, err = ws.Read(ctx); err != nil {
		return err
	}
	if !strings.Contains(string(data), `"ready"`) {
		return fmt.Errorf("unexpected answer %s", data)
	}

	closed := ws.CloseRead(ctx)
	go func() {
		time.Sleep(every * time.Duration(i%100) / 100)
		tick := time.NewTicker(every)
		defer tick.Stop()
		for {
			err := ws.Write(closed, websocket.MessageText, []byte(`{"type":"beat"}`))
			if ctx.Err() != nil {
				return
			}
			if err != nil {
				lost.Add(1)
				return
			}
			select {
			case <-closed.Done():
			case <-tick.C:
			}
		}
	}()
	return nil
}

func output(name string, args ...string) string {
	out, err := exec.Command(name, args...).Output()
	if err != nil {
		log.Fatalf("%s: %v", name, err)
	}
	return strings.TrimSpace(string(out))
}
