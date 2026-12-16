package server_test

import (
	"bytes"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/MawinSkalet/LiveOps-Sandbox/apps/demo-api/internal/server"
)

func stableConfig() server.Config {
	return server.Config{
		ReleaseVersion:        "v1.0.0-stable",
		ReleaseChannel:        "stable",
		GitCommit:             "abc1234",
		RuntimeEnv:            "local",
		ExecutedVersion:       "v1.0.0-stable",
		FaultInjectionEnabled: false,
		OperatorTestHeader:    "X-LiveOps-Fault-Mode",
		OperatorTestToken:     "test-secret-token",
		CORSAllowedOrigin:     "*",
	}
}

func candidateConfig() server.Config {
	return server.Config{
		ReleaseVersion:        "v1.1.0-candidate",
		ReleaseChannel:        "candidate",
		GitCommit:             "def5678",
		RuntimeEnv:            "local",
		ExecutedVersion:       "v1.1.0-candidate",
		FaultInjectionEnabled: true,
		OperatorTestHeader:    "X-LiveOps-Fault-Mode",
		OperatorTestToken:     "test-secret-token",
		CORSAllowedOrigin:     "*",
	}
}

func assertStandardHeaders(t *testing.T, resp *http.Response, cfg server.Config) {
	t.Helper()
	required := map[string]string{
		"X-Release-Version":  cfg.ReleaseVersion,
		"X-Git-Commit":       cfg.GitCommit,
		"X-Runtime-Env":      cfg.RuntimeEnv,
		"X-Executed-Version": cfg.ExecutedVersion,
	}
	for k, want := range required {
		if got := resp.Header.Get(k); got != want {
			t.Fatalf("header %s = %q, want %q", k, got, want)
		}
	}
	if reqID := resp.Header.Get("X-Request-Id"); reqID == "" {
		t.Fatal("expected non-empty X-Request-Id header")
	}
}

func decodeJSONBody(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var body map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &body); err != nil {
		t.Fatalf("failed to decode JSON response %q: %v", rec.Body.String(), err)
	}
	return body
}

func TestHealthReadinessVersionAndProduct(t *testing.T) {
	stableH := server.NewHandler(stableConfig())
	candidateH := server.NewHandler(candidateConfig())

	// /healthz
	rec := httptest.NewRecorder()
	stableH.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/healthz", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("/healthz status = %d, want 200", rec.Code)
	}
	assertStandardHeaders(t, rec.Result(), stableConfig())
	if got := decodeJSONBody(t, rec)["status"]; got != "ok" {
		t.Fatalf("/healthz status field = %v, want ok", got)
	}

	// /readyz
	rec = httptest.NewRecorder()
	stableH.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/readyz", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("/readyz status = %d, want 200", rec.Code)
	}
	readyBody := decodeJSONBody(t, rec)
	if readyBody["status"] != "ready" || readyBody["release"] != "v1.0.0-stable" {
		t.Fatalf("unexpected /readyz payload: %v", readyBody)
	}

	// /version stable vs candidate
	rec = httptest.NewRecorder()
	stableH.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/version", nil))
	stableVer := decodeJSONBody(t, rec)
	if stableVer["failure_capable"] != false {
		t.Fatalf("stable failure_capable = %v, want false", stableVer["failure_capable"])
	}

	rec = httptest.NewRecorder()
	candidateH.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/version", nil))
	candVer := decodeJSONBody(t, rec)
	if candVer["failure_capable"] != true {
		t.Fatalf("candidate failure_capable = %v, want true", candVer["failure_capable"])
	}

	// /product
	rec = httptest.NewRecorder()
	stableH.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, "/product", nil))
	if rec.Code != http.StatusOK {
		t.Fatalf("/product status = %d, want 200", rec.Code)
	}
	prod := decodeJSONBody(t, rec)
	if prod["sku"] != server.ProductSKU || prod["unit_price_thb"] != float64(server.ProductPriceTHB) {
		t.Fatalf("unexpected /product payload: %v", prod)
	}
}

func TestRequestIDValidationAndReuse(t *testing.T) {
	h := server.NewHandler(stableConfig())

	// Valid request ID is preserved.
	req := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	req.Header.Set("X-Request-Id", "req_custom-01.test")
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if got := rec.Header().Get("X-Request-Id"); got != "req_custom-01.test" {
		t.Fatalf("valid X-Request-Id = %q, want req_custom-01.test", got)
	}

	// Oversized/unsafe request ID is regenerated.
	badReq := httptest.NewRequest(http.MethodGet, "/healthz", nil)
	badReq.Header.Set("X-Request-Id", strings.Repeat("x", 80))
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, badReq)
	if got := rec.Header().Get("X-Request-Id"); !strings.HasPrefix(got, "req_") {
		t.Fatalf("expected regenerated req_* ID, got %q", got)
	}
}

func TestValidCheckoutTotals(t *testing.T) {
	h := server.NewHandler(stableConfig())
	cases := []struct {
		qty   int
		total int
	}{
		{qty: 1, total: 490},
		{qty: 2, total: 980},
		{qty: 5, total: 2450},
	}

	for _, tc := range cases {
		payload, _ := json.Marshal(map[string]any{
			"sku":      server.ProductSKU,
			"quantity": tc.qty,
		})
		req := httptest.NewRequest(http.MethodPost, "/checkout", bytes.NewReader(payload))
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("qty=%d status = %d, want 200 (%s)", tc.qty, rec.Code, rec.Body.String())
		}
		assertStandardHeaders(t, rec.Result(), stableConfig())
		body := decodeJSONBody(t, rec)
		if body["status"] != "approved" || body["total_thb"] != float64(tc.total) {
			t.Fatalf("qty=%d unexpected body: %v", tc.qty, body)
		}
	}
}

func TestInvalidCheckoutInputsReturn400(t *testing.T) {
	h := server.NewHandler(stableConfig())
	badBodies := []string{
		`{not json}`,
		`{"sku":"WRONG-SKU","quantity":1}`,
		`{"sku":"LIVEOPS-PASS-01","quantity":0}`,
		`{"sku":"LIVEOPS-PASS-01","quantity":6}`,
		`{"sku":"LIVEOPS-PASS-01","quantity":1,"unexpected":"field"}`,
		`{"sku":"LIVEOPS-PASS-01","quantity":1}{"extra":true}`,
	}

	for i, raw := range badBodies {
		req := httptest.NewRequest(http.MethodPost, "/checkout", strings.NewReader(raw))
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)

		if rec.Code != http.StatusBadRequest {
			t.Fatalf("case %d (%s): status = %d, want 400", i, raw, rec.Code)
		}
		assertStandardHeaders(t, rec.Result(), stableConfig())
		body := decodeJSONBody(t, rec)
		if body["error_code"] != "INVALID_CHECKOUT_INPUT" {
			t.Fatalf("case %d: error_code = %v, want INVALID_CHECKOUT_INPUT", i, body["error_code"])
		}
	}
}

func TestRestrictedFaultTriggerMatrix(t *testing.T) {
	validPayload := `{"sku":"LIVEOPS-PASS-01","quantity":2}`

	t.Run("candidate with fault header and valid token returns 500 on checkout and test route", func(t *testing.T) {
		cfg := candidateConfig()
		h := server.NewHandler(cfg)
		for _, path := range []string{"/checkout", "/test/checkout"} {
			req := httptest.NewRequest(http.MethodPost, path, strings.NewReader(validPayload))
			req.Header.Set("X-LiveOps-Fault-Mode", "checkout-500")
			req.Header.Set("X-LiveOps-Test-Token", "test-secret-token")
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, req)

			if rec.Code != http.StatusInternalServerError {
				t.Fatalf("%s status = %d, want 500", path, rec.Code)
			}
			assertStandardHeaders(t, rec.Result(), cfg)
			body := decodeJSONBody(t, rec)
			if body["error_code"] != "CHECKOUT_CANDIDATE_FAULT" || body["status"] != "failed" {
				t.Fatalf("%s unexpected fault body: %v", path, body)
			}
		}
	})

	t.Run("candidate rejects missing or wrong token and stays 200", func(t *testing.T) {
		cfg := candidateConfig()
		h := server.NewHandler(cfg)
		for _, tok := range []string{"", "wrong-token"} {
			req := httptest.NewRequest(http.MethodPost, "/checkout", strings.NewReader(validPayload))
			req.Header.Set("X-LiveOps-Fault-Mode", "checkout-500")
			if tok != "" {
				req.Header.Set("X-LiveOps-Test-Token", tok)
			}
			rec := httptest.NewRecorder()
			h.ServeHTTP(rec, req)

			if rec.Code != http.StatusOK {
				t.Fatalf("token=%q status = %d, want 200", tok, rec.Code)
			}
		}
	})

	t.Run("candidate without fault header stays 200 even with valid token", func(t *testing.T) {
		cfg := candidateConfig()
		h := server.NewHandler(cfg)
		req := httptest.NewRequest(http.MethodPost, "/test/checkout", strings.NewReader(validPayload))
		req.Header.Set("X-LiveOps-Test-Token", "test-secret-token")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d, want 200", rec.Code)
		}
	})

	t.Run("stable always stays 200 even if fault env were misconfigured", func(t *testing.T) {
		cfg := stableConfig()
		cfg.FaultInjectionEnabled = true // Defense-in-depth: channel=stable still disables fault.
		if cfg.FailureCapable() {
			t.Fatal("stable channel must never be FailureCapable")
		}
		h := server.NewHandler(cfg)
		req := httptest.NewRequest(http.MethodPost, "/test/checkout", strings.NewReader(validPayload))
		req.Header.Set("X-LiveOps-Fault-Mode", "checkout-500")
		req.Header.Set("X-LiveOps-Test-Token", "test-secret-token")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("stable status = %d, want 200", rec.Code)
		}
	})

	t.Run("invalid payload returns 400 even when valid fault headers are sent", func(t *testing.T) {
		cfg := candidateConfig()
		h := server.NewHandler(cfg)
		req := httptest.NewRequest(http.MethodPost, "/test/checkout", strings.NewReader(`{"sku":"LIVEOPS-PASS-01","quantity":99}`))
		req.Header.Set("X-LiveOps-Fault-Mode", "checkout-500")
		req.Header.Set("X-LiveOps-Test-Token", "test-secret-token")
		rec := httptest.NewRecorder()
		h.ServeHTTP(rec, req)

		if rec.Code != http.StatusBadRequest {
			t.Fatalf("invalid payload with fault headers status = %d, want 400", rec.Code)
		}
		body := decodeJSONBody(t, rec)
		if body["error_code"] != "INVALID_CHECKOUT_INPUT" {
			t.Fatalf("error_code = %v, want INVALID_CHECKOUT_INPUT", body["error_code"])
		}
	})
}

func TestCORSAndMethodHandling(t *testing.T) {
	h := server.NewHandler(stableConfig())

	// OPTIONS preflight
	req := httptest.NewRequest(http.MethodOptions, "/checkout", nil)
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusNoContent {
		t.Fatalf("OPTIONS status = %d, want 204", rec.Code)
	}
	assertStandardHeaders(t, rec.Result(), stableConfig())

	// Wrong method
	req = httptest.NewRequest(http.MethodGet, "/checkout", nil)
	rec = httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("GET /checkout status = %d, want 405", rec.Code)
	}
}
