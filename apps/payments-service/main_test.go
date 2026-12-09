package main

import (
	"bytes"
	"encoding/json"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"testing"

	"gitlab.bank.local/dbp/payments-service/internal/platform"
)

func newTestServer(t *testing.T) *httptest.Server {
	t.Helper()
	log := slog.New(slog.NewTextHandler(io.Discard, nil))
	srv := httptest.NewServer(newMux(log, platform.NewMetrics(service), &platform.Health{}, newStore()))
	t.Cleanup(srv.Close)
	return srv
}

func post(t *testing.T, url, key string, body any) *http.Response {
	t.Helper()
	b, _ := json.Marshal(body)
	req, _ := http.NewRequest(http.MethodPost, url+"/api/payments/v1/payments", bytes.NewReader(b))
	req.Header.Set("Content-Type", "application/json")
	if key != "" {
		req.Header.Set("Idempotency-Key", key)
	}
	res, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	return res
}

var valid = PaymentRequest{FromAccount: "100200300", ToAccount: "100200999", Amount: "1500.00", Currency: "LKR", Reference: "rent"}

func TestIdempotencyKeyRequired(t *testing.T) {
	srv := newTestServer(t)
	if res := post(t, srv.URL, "", valid); res.StatusCode != http.StatusBadRequest {
		t.Fatalf("want 400 without key, got %d", res.StatusCode)
	}
}

func TestReplayReturnsSamePayment(t *testing.T) {
	srv := newTestServer(t)
	key := "4f1c2a7e-9b3d-4e55-a1c2-000000000001"

	first := post(t, srv.URL, key, valid)
	if first.StatusCode != http.StatusCreated {
		t.Fatalf("want 201, got %d", first.StatusCode)
	}
	var p1, p2 Payment
	_ = json.NewDecoder(first.Body).Decode(&p1)

	second := post(t, srv.URL, key, valid)
	if second.StatusCode != http.StatusOK || second.Header.Get("Idempotent-Replayed") != "true" {
		t.Fatalf("replay should return 200 + Idempotent-Replayed, got %d", second.StatusCode)
	}
	_ = json.NewDecoder(second.Body).Decode(&p2)
	if p1.ID != p2.ID {
		t.Fatalf("replay created a second payment: %s vs %s", p1.ID, p2.ID)
	}
}

func TestKeyReuseWithDifferentBodyRejected(t *testing.T) {
	srv := newTestServer(t)
	key := "4f1c2a7e-9b3d-4e55-a1c2-000000000002"
	post(t, srv.URL, key, valid)

	other := valid
	other.Amount = "9999.00"
	if res := post(t, srv.URL, key, other); res.StatusCode != http.StatusConflict {
		t.Fatalf("want 409 on key reuse with different body, got %d", res.StatusCode)
	}
}

func TestValidation(t *testing.T) {
	srv := newTestServer(t)
	cases := map[string]PaymentRequest{
		"float amount":  {FromAccount: "100200300", ToAccount: "100200999", Amount: "15.5", Currency: "LKR"},
		"same account":  {FromAccount: "100200300", ToAccount: "100200300", Amount: "10.00", Currency: "LKR"},
		"zero amount":   {FromAccount: "100200300", ToAccount: "100200999", Amount: "0.00", Currency: "LKR"},
		"bad currency":  {FromAccount: "100200300", ToAccount: "100200999", Amount: "10.00", Currency: "rupees"},
		"short account": {FromAccount: "123", ToAccount: "100200999", Amount: "10.00", Currency: "LKR"},
	}
	i := 0
	for name, c := range cases {
		i++
		key := "validation-case-key-000" + string(rune('a'+i))
		if res := post(t, srv.URL, key, c); res.StatusCode != http.StatusUnprocessableEntity {
			t.Errorf("%s: want 422, got %d", name, res.StatusCode)
		}
	}
}
