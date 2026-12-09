// accounts-service: read side of customer accounts.
//
// This is deliberately a thin stand-in for the real service - the point of
// the assessment is the platform around it - but it behaves the way the
// platform expects a well-behaved workload to behave: JSON logs, Prometheus
// metrics, separate liveness/readiness, graceful shutdown, no state on disk,
// and cache headers that tell the ingress what it may and may not cache.
package main

import (
	"encoding/json"
	"log/slog"
	"net/http"
	"os"
	"strings"
	"time"

	"gitlab.bank.local/dbp/accounts-service/internal/platform"
)

const service = "accounts-service"

// version is set at build time with -ldflags "-X main.version=..."
var version = "dev"

type Account struct {
	ID       string `json:"id"`
	Currency string `json:"currency"`
	Balance  string `json:"balance"` // decimal as string - never float for money
	Status   string `json:"status"`
}

type Product struct {
	Code         string `json:"code"`
	Name         string `json:"name"`
	InterestRate string `json:"interestRate"`
}

// In-memory fixtures. The real service reads from PostgreSQL through the
// HAProxy RW/RO endpoints with credentials issued by Vault.
var accounts = map[string]Account{
	"100200300": {ID: "100200300", Currency: "LKR", Balance: "152340.75", Status: "ACTIVE"},
	"100200301": {ID: "100200301", Currency: "USD", Balance: "2100.00", Status: "ACTIVE"},
}

var products = []Product{
	{Code: "SAV-STD", Name: "Standard Savings", InterestRate: "4.25"},
	{Code: "SAV-YTH", Name: "Youth Saver", InterestRate: "5.00"},
	{Code: "CUR-BIZ", Name: "Business Current", InterestRate: "0.00"},
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func newMux(log *slog.Logger, m *platform.Metrics, h *platform.Health) *http.ServeMux {
	mux := http.NewServeMux()

	// Public reference data: safe to cache at the ingress for a short time.
	mux.HandleFunc("GET /api/accounts/v1/products", platform.Instrument(log, m, "/api/accounts/v1/products",
		func(w http.ResponseWriter, _ *http.Request) {
			w.Header().Set("Cache-Control", "public, max-age=60")
			writeJSON(w, http.StatusOK, products)
		}))

	// Customer data: must never be cached anywhere.
	mux.HandleFunc("GET /api/accounts/v1/accounts/{id}", platform.Instrument(log, m, "/api/accounts/v1/accounts/{id}",
		func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Cache-Control", "no-store")
			if !strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") {
				writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "missing bearer token"})
				return
			}
			acc, ok := accounts[r.PathValue("id")]
			if !ok {
				writeJSON(w, http.StatusNotFound, map[string]string{"error": "account not found"})
				return
			}
			writeJSON(w, http.StatusOK, acc)
		}))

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
		Handler:           newMux(log, metrics, health),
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
