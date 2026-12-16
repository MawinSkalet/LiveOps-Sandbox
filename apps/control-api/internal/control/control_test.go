package control_test

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/MawinSkalet/LiveOps-Sandbox/apps/control-api/internal/control"
)

type fakeClock struct {
	now time.Time
}

func (c *fakeClock) Now() time.Time {
	return c.now
}

func (c *fakeClock) Advance(d time.Duration) {
	c.now = c.now.Add(d)
}

func newTestServer(t *testing.T) (http.Handler, *fakeClock) {
	t.Helper()
	clock := &fakeClock{now: time.Date(2026, 12, 16, 12, 0, 0, 0, time.UTC)}
	cfg := control.Config{
		ControlMode:         "local",
		OperatorBearerToken: "op-secret-token",
		CORSAllowedOrigin:   "*",
	}
	h := control.NewHandler(
		cfg,
		control.NewBearerTokenAuthorizer(cfg.OperatorBearerToken),
		control.NewLocalTrafficRouter(clock.Now),
		control.NewLocalLockManager(clock.Now),
	)
	return h, clock
}

func doReq(h http.Handler, method, path, body, token, role string) *httptest.ResponseRecorder {
	var reader *strings.Reader
	if body == "" {
		reader = strings.NewReader("")
	} else {
		reader = strings.NewReader(body)
	}
	req := httptest.NewRequest(method, path, reader)
	req.Header.Set("Content-Type", "application/json")
	if token != "" {
		req.Header.Set("Authorization", "Bearer "+token)
	}
	if role != "" {
		req.Header.Set("X-Operator-Role", role)
	}
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, req)
	return rec
}

func decodeMap(t *testing.T, rec *httptest.ResponseRecorder) map[string]any {
	t.Helper()
	var m map[string]any
	if err := json.Unmarshal(rec.Body.Bytes(), &m); err != nil {
		t.Fatalf("failed to decode JSON %q: %v", rec.Body.String(), err)
	}
	return m
}

func TestAuthorizationEnforcement(t *testing.T) {
	h, _ := newTestServer(t)

	mutating := []struct {
		path string
		body string
	}{
		{"/control/traffic", `{"candidate_pct":10}`},
		{"/control/rollback", `{}`},
		{"/control/load-test/start", `{"rps":20,"duration_sec":90,"max_vus":10,"retries":0}`},
		{"/control/load-test/stop", `{}`},
	}

	for _, tc := range mutating {
		// Missing / wrong token -> 401
		recNoAuth := doReq(h, http.MethodPost, tc.path, tc.body, "", "")
		if recNoAuth.Code != http.StatusUnauthorized {
			t.Fatalf("%s without token status = %d, want 401", tc.path, recNoAuth.Code)
		}

		recWrong := doReq(h, http.MethodPost, tc.path, tc.body, "wrong-token", "operator")
		if recWrong.Code != http.StatusUnauthorized {
			t.Fatalf("%s wrong token status = %d, want 401", tc.path, recWrong.Code)
		}

		// Valid token without operator role -> 403
		recVisitor := doReq(h, http.MethodPost, tc.path, tc.body, "op-secret-token", "visitor")
		if recVisitor.Code != http.StatusForbidden {
			t.Fatalf("%s visitor role status = %d, want 403", tc.path, recVisitor.Code)
		}
	}
}

func TestTrafficShiftAndInvalidWeight(t *testing.T) {
	h, _ := newTestServer(t)

	for _, pct := range []int{10, 50, 100, 0} {
		rec := doReq(h, http.MethodPost, "/control/traffic", `{"candidate_pct":`+stringFromInt(pct)+`}`, "op-secret-token", "operator")
		if rec.Code != http.StatusOK {
			t.Fatalf("shift %d status = %d, want 200 (%s)", pct, rec.Code, rec.Body.String())
		}
		body := decodeMap(t, rec)
		weights := body["configured_weights"].(map[string]any)
		if int(weights["candidate_pct"].(float64)) != pct || int(weights["stable_pct"].(float64)) != 100-pct {
			t.Fatalf("unexpected weights for %d: %v", pct, weights)
		}
	}

	badRec := doReq(h, http.MethodPost, "/control/traffic", `{"candidate_pct":33}`, "op-secret-token", "operator")
	if badRec.Code != http.StatusBadRequest {
		t.Fatalf("invalid weight 33 status = %d, want 400", badRec.Code)
	}
}

func TestLoadTestLimitsValidation(t *testing.T) {
	h, _ := newTestServer(t)

	invalidPayloads := []string{
		`{"rps":21,"duration_sec":90,"max_vus":10,"retries":0}`,
		`{"rps":20,"duration_sec":91,"max_vus":10,"retries":0}`,
		`{"rps":20,"duration_sec":90,"max_vus":11,"retries":0}`,
		`{"rps":20,"duration_sec":90,"max_vus":10,"retries":1}`,
		`{"rps":0,"duration_sec":90,"max_vus":10,"retries":0}`,
	}

	for i, p := range invalidPayloads {
		rec := doReq(h, http.MethodPost, "/control/load-test/start", p, "op-secret-token", "operator")
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("payload %d (%s) status = %d, want 400", i, p, rec.Code)
		}
	}
}

func TestLockDuplicateStartRollbackAndCooldown(t *testing.T) {
	h, clock := newTestServer(t)
	validStart := `{"rps":20,"duration_sec":90,"max_vus":10,"retries":0}`

	// 1. Shift canary to 10%
	if rec := doReq(h, http.MethodPost, "/control/traffic", `{"candidate_pct":10}`, "op-secret-token", "operator"); rec.Code != http.StatusOK {
		t.Fatalf("shift 10 failed: %d", rec.Code)
	}

	// 2. Start bounded k6 job -> 202
	recStart := doReq(h, http.MethodPost, "/control/load-test/start", validStart, "op-secret-token", "operator")
	if recStart.Code != http.StatusAccepted {
		t.Fatalf("start status = %d, want 202 (%s)", recStart.Code, recStart.Body.String())
	}

	// 3. Duplicate start while job active -> 409 Conflict
	recDup := doReq(h, http.MethodPost, "/control/load-test/start", validStart, "op-secret-token", "operator")
	if recDup.Code != http.StatusConflict {
		t.Fatalf("duplicate start status = %d, want 409", recDup.Code)
	}

	// 4. Rollback MUST succeed even while load test is active
	recRb := doReq(h, http.MethodPost, "/control/rollback", `{}`, "op-secret-token", "operator")
	if recRb.Code != http.StatusOK {
		t.Fatalf("rollback while active status = %d, want 200", recRb.Code)
	}
	rbWeights := decodeMap(t, recRb)["configured_weights"].(map[string]any)
	if int(rbWeights["stable_pct"].(float64)) != 100 || int(rbWeights["candidate_pct"].(float64)) != 0 {
		t.Fatalf("unexpected rollback weights: %v", rbWeights)
	}

	// 5. Emergency stop -> 200 and activates 5-minute cooldown
	recStop := doReq(h, http.MethodPost, "/control/load-test/stop", `{}`, "op-secret-token", "operator")
	if recStop.Code != http.StatusOK {
		t.Fatalf("stop status = %d, want 200", recStop.Code)
	}

	// 6. Immediate restart during cooldown -> 429 Too Many Requests
	recCooldown := doReq(h, http.MethodPost, "/control/load-test/start", validStart, "op-secret-token", "operator")
	if recCooldown.Code != http.StatusTooManyRequests {
		t.Fatalf("start during cooldown status = %d, want 429", recCooldown.Code)
	}

	// 7. Rollback remains available during cooldown
	recRbCool := doReq(h, http.MethodPost, "/control/rollback", `{}`, "op-secret-token", "operator")
	if recRbCool.Code != http.StatusOK {
		t.Fatalf("rollback during cooldown status = %d, want 200", recRbCool.Code)
	}

	// 8. After 5 minutes cooldown expires, next start succeeds (run #2)
	clock.Advance(5*time.Minute + time.Second)
	recAfter := doReq(h, http.MethodPost, "/control/load-test/start", validStart, "op-secret-token", "operator")
	if recAfter.Code != http.StatusAccepted {
		t.Fatalf("start after cooldown status = %d, want 202 (%s)", recAfter.Code, recAfter.Body.String())
	}
}

func TestDailyCap10RunsEnforced(t *testing.T) {
	h, clock := newTestServer(t)
	validStart := `{"rps":10,"duration_sec":30,"max_vus":5,"retries":0}`

	for run := 1; run <= 10; run++ {
		rec := doReq(h, http.MethodPost, "/control/load-test/start", validStart, "op-secret-token", "operator")
		if rec.Code != http.StatusAccepted {
			t.Fatalf("run %d status = %d, want 202 (%s)", run, rec.Code, rec.Body.String())
		}
		clock.Advance(31*time.Second + 5*time.Minute + time.Second)
	}

	// 11th run on same UTC day -> 429 Daily Cap Reached
	rec11 := doReq(h, http.MethodPost, "/control/load-test/start", validStart, "op-secret-token", "operator")
	if rec11.Code != http.StatusTooManyRequests {
		t.Fatalf("11th run status = %d, want 429", rec11.Code)
	}
	if code := decodeMap(t, rec11)["error_code"]; code != "DAILY_CAP_REACHED" {
		t.Fatalf("11th run error_code = %v, want DAILY_CAP_REACHED", code)
	}
}

func stringFromInt(v int) string {
	b, _ := json.Marshal(v)
	return string(b)
}
