package main

import (
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"gitlab.bank.local/dbp/accounts-service/internal/platform"
)

func testServer(t *testing.T) (*httptest.Server, *platform.Health) {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	h := &platform.Health{}
	srv := httptest.NewServer(newMux(log, platform.NewMetrics(service), h))
	t.Cleanup(srv.Close)
	return srv, h
}

func TestProductsAreCacheable(t *testing.T) {
	srv, _ := testServer(t)
	res, err := http.Get(srv.URL + "/api/accounts/v1/products")
	if err != nil {
		t.Fatal(err)
	}
	if res.StatusCode != http.StatusOK {
		t.Fatalf("want 200, got %d", res.StatusCode)
	}
	if cc := res.Header.Get("Cache-Control"); !strings.Contains(cc, "public") {
		t.Fatalf("products should be publicly cacheable, got %q", cc)
	}
}

func TestAccountRequiresAuthAndIsNeverCached(t *testing.T) {
	srv, _ := testServer(t)

	res, _ := http.Get(srv.URL + "/api/accounts/v1/accounts/100200300")
	if res.StatusCode != http.StatusUnauthorized {
		t.Fatalf("want 401 without token, got %d", res.StatusCode)
	}

	req, _ := http.NewRequest(http.MethodGet, srv.URL+"/api/accounts/v1/accounts/100200300", nil)
	req.Header.Set("Authorization", "Bearer test")
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	if res.StatusCode != http.StatusOK {
		t.Fatalf("want 200, got %d", res.StatusCode)
	}
	if cc := res.Header.Get("Cache-Control"); cc != "no-store" {
		t.Fatalf("account data must be no-store, got %q", cc)
	}
}

func TestReadinessFollowsState(t *testing.T) {
	srv, h := testServer(t)

	res, _ := http.Get(srv.URL + "/readyz")
	if res.StatusCode != http.StatusServiceUnavailable {
		t.Fatalf("not ready before startup, got %d", res.StatusCode)
	}
	h.SetReady(true)
	res, _ = http.Get(srv.URL + "/readyz")
	if res.StatusCode != http.StatusOK {
		t.Fatalf("ready after startup, got %d", res.StatusCode)
	}
}

func TestMetricsExposed(t *testing.T) {
	srv, _ := testServer(t)
	_, _ = http.Get(srv.URL + "/api/accounts/v1/products")
	res, _ := http.Get(srv.URL + "/metrics")
	body, _ := io.ReadAll(res.Body)
	if !strings.Contains(string(body), `http_requests_total{service="accounts-service",route="/api/accounts/v1/products",method="GET",code="200"} 1`) {
		t.Fatalf("expected request counter in metrics, got:\n%s", body)
	}
}
