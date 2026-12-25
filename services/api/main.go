// The Lullacast connection server introduces two phones that are away from
// each other. It passes on messages it cannot read and never carries media.
package main

import (
	"context"
	"errors"
	"fmt"
	"log"
	"log/slog"
	"net"
	"net/http"
	"os"
	"os/signal"
	"strconv"
	"syscall"
	"time"
)

type config struct {
	listen         string
	trustProxy     bool
	maxConnections int
	maxPerAddress  int
	lostAfter      time.Duration

	turnKeyID string
	turnToken string
	relayCap  int
	relayTTL  time.Duration
	stateFile string
}

func readConfig(get func(string) string) (config, error) {
	var problems []error
	text := func(name, fallback string) string {
		if v := get(name); v != "" {
			return v
		}
		return fallback
	}
	number := func(name string, fallback, min int) int {
		n, err := strconv.Atoi(text(name, strconv.Itoa(fallback)))
		if err != nil || n < min {
			problems = append(problems, fmt.Errorf("%s must be a whole number, at least %d", name, min))
		}
		return n
	}
	duration := func(name string, fallback, min, max time.Duration) time.Duration {
		d, err := time.ParseDuration(text(name, fallback.String()))
		if err != nil || d < min || d > max {
			problems = append(problems, fmt.Errorf("%s must be from %s to %s", name, min, max))
		}
		return d
	}
	cfg := config{
		listen:         text("LISTEN", ":8080"),
		trustProxy:     get("TRUST_PROXY") == "true",
		maxConnections: number("MAX_CONNECTIONS", 2000, 1),
		maxPerAddress:  number("MAX_CONNECTIONS_PER_ADDRESS", 100, 1),
		lostAfter:      duration("LOST_AFTER", 45*time.Second, 3*beatEvery, 10*time.Minute),
		turnKeyID:      get("CLOUDFLARE_TURN_KEY_ID"),
		turnToken:      get("CLOUDFLARE_TURN_KEY_TOKEN"),
		// Cloudflare allows at most 48 hours.
		relayTTL:  duration("RELAY_TTL", 12*time.Hour, time.Minute, 48*time.Hour),
		stateFile: text("STATE_FILE", "/data/relay.json"),
	}
	if (cfg.turnKeyID == "") != (cfg.turnToken == "") {
		problems = append(problems, errors.New("set both CLOUDFLARE_TURN_KEY_ID and CLOUDFLARE_TURN_KEY_TOKEN, or neither"))
	}
	if cfg.turnKeyID != "" {
		// No default: whoever pays for the relay chooses the cap.
		cfg.relayCap = number("RELAY_MONTHLY_CAP", -1, 0)
	}
	return cfg, errors.Join(problems...)
}

// withoutDetails replaces net/http's own log lines, which quote addresses.
type withoutDetails struct{ log *slog.Logger }

func (w withoutDetails) Write(p []byte) (int, error) {
	w.log.Warn("http server error")
	return len(p), nil
}

func newHTTPServer(cfg config, logger *slog.Logger, handler http.Handler) *http.Server {
	return &http.Server{
		Addr:              cfg.listen,
		Handler:           handler,
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       30 * time.Second,
		MaxHeaderBytes:    8 << 10,
		ErrorLog:          log.New(withoutDetails{logger}, "", 0),
	}
}

func run(logger *slog.Logger) error {
	cfg, err := readConfig(os.Getenv)
	if err != nil {
		return err
	}
	var relay *cappedRelay
	if cfg.turnKeyID != "" {
		provider := cloudflare{base: cloudflareBase, keyID: cfg.turnKeyID, token: cfg.turnToken, http: &http.Client{}}
		if relay, err = newCappedRelay(provider, cfg.relayTTL, cfg.relayCap, cfg.stateFile, time.Now); err != nil {
			return err
		}
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()

	s := newServer(cfg, logger, logReporter{logger}, relay, time.Now)
	web := newHTTPServer(cfg, logger, s.handler())
	go s.sweepUntil(ctx)
	failed := make(chan error, 1)
	go func() { failed <- web.ListenAndServe() }()
	logger.Info("started", "relay", relay != nil)

	select {
	case err := <-failed:
		return err
	case <-ctx.Done():
	}
	logger.Info("stopping")
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	err = web.Shutdown(ctx)
	// That leaves WebSockets alone. Tell the phones, and give it a moment to arrive.
	s.hub.shutDown()
	time.Sleep(time.Second)
	return err
}

// healthy lets the container check itself: its image has no shell or curl.
func healthy() bool {
	cfg, err := readConfig(os.Getenv)
	if err != nil {
		return false
	}
	_, port, err := net.SplitHostPort(cfg.listen)
	if err != nil {
		return false
	}
	client := http.Client{Timeout: 3 * time.Second}
	res, err := client.Get("http://127.0.0.1:" + port + "/healthz")
	if err != nil {
		return false
	}
	res.Body.Close()
	return res.StatusCode == http.StatusOK
}

func main() {
	if len(os.Args) == 2 && os.Args[1] == "health" {
		if !healthy() {
			os.Exit(1)
		}
		return
	}
	logger := slog.New(slog.NewJSONHandler(os.Stdout, nil))
	if err := run(logger); err != nil {
		logger.Error("stopped", "why", err.Error())
		os.Exit(1)
	}
}
