// Package platform holds the boring-but-important bits every service needs:
// structured logging, Prometheus metrics, health/readiness and graceful
// shutdown. Kept dependency-free on purpose (stdlib only) so the image has
// nothing to patch except the Go toolchain itself.
package platform

import (
	"context"
	"errors"
	"fmt"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"sort"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

// ---------------------------------------------------------------- metrics --

var latencyBuckets = []float64{0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1, 2.5, 5}

type histogram struct {
	counts []uint64
	sum    float64
	count  uint64
}

// Metrics is a tiny Prometheus exposition implementation covering what the
// SLO alerts need: request counter and latency histogram by route/method/code.
type Metrics struct {
	service string
	mu      sync.Mutex
	reqs    map[string]uint64     // key: route|method|code
	lat     map[string]*histogram // key: route|method
	started time.Time
}

func NewMetrics(service string) *Metrics {
	return &Metrics{service: service, reqs: map[string]uint64{}, lat: map[string]*histogram{}, started: time.Now()}
}

func (m *Metrics) observe(route, method string, code int, d time.Duration) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.reqs[route+"|"+method+"|"+strconv.Itoa(code)]++
	k := route + "|" + method
	h, ok := m.lat[k]
	if !ok {
		h = &histogram{counts: make([]uint64, len(latencyBuckets))}
		m.lat[k] = h
	}
	s := d.Seconds()
	for i, b := range latencyBuckets {
		if s <= b {
			h.counts[i]++
		}
	}
	h.sum += s
	h.count++
}

func (m *Metrics) ServeHTTP(w http.ResponseWriter, _ *http.Request) {
	m.mu.Lock()
	defer m.mu.Unlock()
	w.Header().Set("Content-Type", "text/plain; version=0.0.4")
	var b strings.Builder

	b.WriteString("# HELP http_requests_total Total HTTP requests.\n# TYPE http_requests_total counter\n")
	for _, k := range sortedKeys(m.reqs) {
		p := strings.Split(k, "|")
		fmt.Fprintf(&b, "http_requests_total{service=%q,route=%q,method=%q,code=%q} %d\n", m.service, p[0], p[1], p[2], m.reqs[k])
	}

	b.WriteString("# HELP http_request_duration_seconds Request latency.\n# TYPE http_request_duration_seconds histogram\n")
	for _, k := range sortedKeys(m.lat) {
		p := strings.Split(k, "|")
		h := m.lat[k]
		for i, le := range latencyBuckets {
			fmt.Fprintf(&b, "http_request_duration_seconds_bucket{service=%q,route=%q,method=%q,le=\"%g\"} %d\n", m.service, p[0], p[1], le, h.counts[i])
		}
		fmt.Fprintf(&b, "http_request_duration_seconds_bucket{service=%q,route=%q,method=%q,le=\"+Inf\"} %d\n", m.service, p[0], p[1], h.count)
		fmt.Fprintf(&b, "http_request_duration_seconds_sum{service=%q,route=%q,method=%q} %g\n", m.service, p[0], p[1], h.sum)
		fmt.Fprintf(&b, "http_request_duration_seconds_count{service=%q,route=%q,method=%q} %d\n", m.service, p[0], p[1], h.count)
	}

	fmt.Fprintf(&b, "# TYPE process_start_time_seconds gauge\nprocess_start_time_seconds %d\n", m.started.Unix())
	_, _ = w.Write([]byte(b.String()))
}

func sortedKeys[V any](m map[string]V) []string {
	keys := make([]string, 0, len(m))
	for k := range m {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

// ------------------------------------------------------------- middleware --

type statusRecorder struct {
	http.ResponseWriter
	code int
}

func (r *statusRecorder) WriteHeader(code int) {
	r.code = code
	r.ResponseWriter.WriteHeader(code)
}

// Instrument wraps a handler with access logging, metrics, request IDs and
// panic recovery. route is the *template* (e.g. /accounts/{id}) so metric
// cardinality stays bounded.
func Instrument(log *slog.Logger, m *Metrics, route string, h http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rid := r.Header.Get("X-Request-Id")
		if rid == "" {
			rid = strconv.FormatInt(start.UnixNano(), 36)
		}
		w.Header().Set("X-Request-Id", rid)
		rec := &statusRecorder{ResponseWriter: w, code: http.StatusOK}

		defer func() {
			if p := recover(); p != nil {
				log.Error("panic", "err", p, "request_id", rid)
				rec.WriteHeader(http.StatusInternalServerError)
			}
			d := time.Since(start)
			m.observe(route, r.Method, rec.code, d)
			log.Info("request", "method", r.Method, "route", route, "status", rec.code,
				"duration_ms", d.Milliseconds(), "request_id", rid)
		}()
		h(rec, r)
	}
}

// ------------------------------------------------------- health + shutdown --

// Health tracks readiness. Readiness goes false as soon as SIGTERM arrives so
// the endpoint is removed from the Service before we stop accepting
// connections - that, plus the preStop sleep, is what makes rolling updates
// and node drains lossless.
type Health struct{ ready atomic.Bool }

func (h *Health) SetReady(v bool) { h.ready.Store(v) }

func (h *Health) Live(w http.ResponseWriter, _ *http.Request) { _, _ = w.Write([]byte("ok\n")) }

func (h *Health) Ready(w http.ResponseWriter, _ *http.Request) {
	if !h.ready.Load() {
		http.Error(w, "not ready", http.StatusServiceUnavailable)
		return
	}
	_, _ = w.Write([]byte("ready\n"))
}

// Run starts the server and blocks until SIGTERM/SIGINT, then drains.
func Run(log *slog.Logger, srv *http.Server, health *Health, drainDelay, shutdownTimeout time.Duration) error {
	errCh := make(chan error, 1)
	go func() {
		log.Info("listening", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
	}()
	health.SetReady(true)

	sig := make(chan os.Signal, 1)
	signal.Notify(sig, syscall.SIGTERM, syscall.SIGINT)
	select {
	case err := <-errCh:
		return err
	case s := <-sig:
		log.Info("shutdown requested", "signal", s.String())
	}

	health.SetReady(false)
	time.Sleep(drainDelay) // let kube-proxy / ingress notice we're gone

	ctx, cancel := context.WithTimeout(context.Background(), shutdownTimeout)
	defer cancel()
	return srv.Shutdown(ctx)
}

// Env returns the environment variable or a default.
func Env(key, def string) string {
	if v, ok := os.LookupEnv(key); ok && v != "" {
		return v
	}
	return def
}

// NewLogger returns a JSON logger with the service name attached.
func NewLogger(service string) *slog.Logger {
	return slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo})).
		With("service", service, "version", Env("APP_VERSION", "dev"))
}
