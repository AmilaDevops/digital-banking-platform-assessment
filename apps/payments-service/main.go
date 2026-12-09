// payments-service: accepts payment instructions.
//
// Stand-in implementation (in-memory store) that still enforces the one rule
// every payments API must get right: idempotency. A client retrying after a
// timeout - or the ingress retrying on its behalf - must never cause a
// second debit. Every POST requires an Idempotency-Key; replays return the
// original result. (In the real service the key is a unique constraint in
// PostgreSQL so it holds across replicas; the in-memory map here is per pod.)
package main

import (
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"log/slog"
	"net/http"
	"os"
	"regexp"
	"sync"
	"time"

	"gitlab.bank.local/dbp/payments-service/internal/platform"
)

const service = "payments-service"

// version is set at build time with -ldflags "-X main.version=..."
var version = "dev"

type PaymentRequest struct {
	FromAccount string `json:"fromAccount"`
	ToAccount   string `json:"toAccount"`
	Amount      string `json:"amount"` // decimal string, e.g. "1500.00"
	Currency    string `json:"currency"`
	Reference   string `json:"reference"`
}

type Payment struct {
	ID        string         `json:"id"`
	Status    string         `json:"status"`
	CreatedAt time.Time      `json:"createdAt"`
	Request   PaymentRequest `json:"request"`
}

var (
	amountRe   = regexp.MustCompile(`^[0-9]{1,13}\.[0-9]{2}$`)
	accountRe  = regexp.MustCompile(`^[0-9]{9,18}$`)
	currencyRe = regexp.MustCompile(`^[A-Z]{3}$`)
)

func (p PaymentRequest) validate() string {
	switch {
	case !accountRe.MatchString(p.FromAccount), !accountRe.MatchString(p.ToAccount):
		return "invalid account number"
	case p.FromAccount == p.ToAccount:
		return "source and destination must differ"
	case !amountRe.MatchString(p.Amount) || p.Amount == "0.00":
		return "amount must be a positive decimal with 2 places"
	case !currencyRe.MatchString(p.Currency):
		return "currency must be ISO 4217"
	}
	return ""
}

type store struct {
	mu          sync.Mutex
	byID        map[string]Payment
	byIdemKey   map[string]string // idempotency key -> payment id
	maxBodySize int64
}

func newStore() *store {
	return &store{byID: map[string]Payment{}, byIdemKey: map[string]string{}, maxBodySize: 16 << 10}
}

func newID() string {
	b := make([]byte, 12)
	_, _ = rand.Read(b)
	return "pay_" + hex.EncodeToString(b)
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func (s *store) create(w http.ResponseWriter, r *http.Request) {
	key := r.Header.Get("Idempotency-Key")
	if len(key) < 16 || len(key) > 64 {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "Idempotency-Key header (16-64 chars) is required"})
		return
	}

	var req PaymentRequest
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, s.maxBodySize))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "malformed request body"})
		return
	}
	if msg := req.validate(); msg != "" {
		writeJSON(w, http.StatusUnprocessableEntity, map[string]string{"error": msg})
		return
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	if id, seen := s.byIdemKey[key]; seen {
		existing := s.byID[id]
		if existing.Request != req {
			writeJSON(w, http.StatusConflict, map[string]string{"error": "Idempotency-Key reused with a different request"})
			return
		}
		w.Header().Set("Idempotent-Replayed", "true")
		writeJSON(w, http.StatusOK, existing)
		return
	}

	p := Payment{ID: newID(), Status: "ACCEPTED", CreatedAt: time.Now().UTC(), Request: req}
	s.byID[p.ID] = p
	s.byIdemKey[key] = p.ID
	writeJSON(w, http.StatusCreated, p)
}

func (s *store) get(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	p, ok := s.byID[r.PathValue("id")]
	s.mu.Unlock()
	if !ok {
		writeJSON(w, http.StatusNotFound, map[string]string{"error": "payment not found"})
		return
	}
	writeJSON(w, http.StatusOK, p)
}

func newMux(log *slog.Logger, m *platform.Metrics, h *platform.Health, s *store) *http.ServeMux {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/payments/v1/payments", platform.Instrument(log, m, "/api/payments/v1/payments", s.create))
	mux.HandleFunc("GET /api/payments/v1/payments/{id}", platform.Instrument(log, m, "/api/payments/v1/payments/{id}", s.get))
	mux.HandleFunc("GET /healthz", h.Live)
	mux.HandleFunc("GET /readyz", h.Ready)
	mux.Handle("GET /metrics", m)
	return mux
}

func main() {
	if _, set := os.LookupEnv("APP_VERSION"); !set {
		_ = os.Setenv("APP_VERSION", version)
	}
	log := platform.NewLogger(service)
	metrics := platform.NewMetrics(service)
	health := &platform.Health{}

	srv := &http.Server{
		Addr:              ":" + platform.Env("PORT", "8080"),
		Handler:           newMux(log, metrics, health, newStore()),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	if err := platform.Run(log, srv, health, 5*time.Second, 20*time.Second); err != nil {
		log.Error("server error", "err", err)
		os.Exit(1)
	}
	log.Info("stopped cleanly")
}
