package control

import (
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

const (
	// Hard server-enforced load test limits aligned with docs/aws-plan.md.
	MaxRPS           = 20
	MaxDurationSec   = 90
	MaxVUs           = 10
	WatchdogSec      = 180
	CooldownDuration = 5 * time.Minute
	MaxRunsPerDay    = 10

	maxBodyBytes = 4096
)

var (
	ErrUnauthorized      = errors.New("missing or invalid bearer token")
	ErrForbidden         = errors.New("caller lacks required operator identity")
	ErrInvalidWeight     = errors.New("candidate_pct must be one of 0, 10, 50, or 100")
	ErrJobAlreadyRunning = errors.New("a bounded load test job is already running")
	ErrCooldownActive    = errors.New("cooldown period active before starting another load test")
	ErrDailyLimitReached = errors.New("daily cap of 10 load test runs has been reached")
)

type Config struct {
	ControlMode         string
	OperatorBearerToken string
	CORSAllowedOrigin   string
}

func LoadConfigFromEnv() Config {
	mode := strings.TrimSpace(os.Getenv("CONTROL_MODE"))
	if mode == "" {
		mode = "local"
	}

	token := os.Getenv("OPERATOR_BEARER_TOKEN")
	if token == "" {
		token = "local-dev-control-token"
	}

	origin := strings.TrimSpace(os.Getenv("CORS_ALLOWED_ORIGIN"))
	if origin == "" {
		origin = "*"
	}

	return Config{
		ControlMode:         mode,
		OperatorBearerToken: token,
		CORSAllowedOrigin:   origin,
	}
}

type TrafficWeights struct {
	StablePct    int    `json:"stable_pct"`
	CandidatePct int    `json:"candidate_pct"`
	UpdatedUTC   string `json:"updated_utc"`
}

type LoadTestRequest struct {
	RPS         int `json:"rps"`
	DurationSec int `json:"duration_sec"`
	MaxVUs      int `json:"max_vus"`
	Retries     int `json:"retries"`
}

type ActiveJob struct {
	JobID               string `json:"job_id"`
	RPS                 int    `json:"rps"`
	DurationSec         int    `json:"duration_sec"`
	MaxVUs              int    `json:"max_vus"`
	StartedUTC          string `json:"started_utc"`
	ExpectedEndUTC      string `json:"expected_end_utc"`
	WatchdogDeadlineUTC string `json:"watchdog_deadline_utc"`
	expiresAt           time.Time
}

type LockStatus struct {
	ActiveJob            *ActiveJob `json:"active_job"`
	CooldownRemainingSec int        `json:"cooldown_remaining_sec"`
	DailyRunsUsed        int        `json:"daily_runs_used"`
	DailyRunsLimit       int        `json:"daily_runs_limit"`
}

type Authorizer interface {
	Authorize(r *http.Request) error
}

type TrafficRouter interface {
	GetWeights() TrafficWeights
	ShiftCandidate(candidatePct int) (TrafficWeights, error)
	Rollback() (TrafficWeights, error)
}

type LockManager interface {
	StartJob(req LoadTestRequest) (ActiveJob, error)
	StopActiveJob() (stopped bool, cooldownUntil time.Time)
	Status() LockStatus
}

// BearerTokenAuthorizer validates Bearer token + explicit operator role for local rehearsal.
type BearerTokenAuthorizer struct {
	expectedToken string
}

func NewBearerTokenAuthorizer(expectedToken string) *BearerTokenAuthorizer {
	return &BearerTokenAuthorizer{expectedToken: expectedToken}
}

func (a *BearerTokenAuthorizer) Authorize(r *http.Request) error {
	if a.expectedToken == "" {
		return ErrUnauthorized
	}

	authHeader := strings.TrimSpace(r.Header.Get("Authorization"))
	const prefix = "Bearer "
	if !strings.HasPrefix(authHeader, prefix) {
		return ErrUnauthorized
	}

	provided := strings.TrimSpace(strings.TrimPrefix(authHeader, prefix))
	if subtle.ConstantTimeCompare([]byte(provided), []byte(a.expectedToken)) != 1 {
		return ErrUnauthorized
	}

	role := strings.TrimSpace(r.Header.Get("X-Operator-Role"))
	if !strings.EqualFold(role, "operator") {
		return ErrForbidden
	}

	return nil
}

// LocalTrafficRouter tracks configured alias weights in memory for local rehearsal.
type LocalTrafficRouter struct {
	mu      sync.RWMutex
	weights TrafficWeights
	nowFn   func() time.Time
}

func NewLocalTrafficRouter(nowFn func() time.Time) *LocalTrafficRouter {
	if nowFn == nil {
		nowFn = func() time.Time { return time.Now().UTC() }
	}
	return &LocalTrafficRouter{
		nowFn: nowFn,
		weights: TrafficWeights{
			StablePct:    100,
			CandidatePct: 0,
			UpdatedUTC:   nowFn().UTC().Format(time.RFC3339),
		},
	}
}

func (r *LocalTrafficRouter) GetWeights() TrafficWeights {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.weights
}

func (r *LocalTrafficRouter) ShiftCandidate(candidatePct int) (TrafficWeights, error) {
	if candidatePct != 0 && candidatePct != 10 && candidatePct != 50 && candidatePct != 100 {
		return TrafficWeights{}, ErrInvalidWeight
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.weights = TrafficWeights{
		StablePct:    100 - candidatePct,
		CandidatePct: candidatePct,
		UpdatedUTC:   r.nowFn().UTC().Format(time.RFC3339),
	}
	return r.weights, nil
}

func (r *LocalTrafficRouter) Rollback() (TrafficWeights, error) {
	return r.ShiftCandidate(0)
}

// LocalLockManager mimics DynamoDB atomic lock + cooldown + daily run cap semantics.
type LocalLockManager struct {
	mu            sync.Mutex
	nowFn         func() time.Time
	active        *ActiveJob
	cooldownUntil time.Time
	dailyDateUTC  string
	dailyCount    int
}

func NewLocalLockManager(nowFn func() time.Time) *LocalLockManager {
	if nowFn == nil {
		nowFn = func() time.Time { return time.Now().UTC() }
	}
	return &LocalLockManager{
		nowFn:        nowFn,
		dailyDateUTC: nowFn().UTC().Format("2006-01-02"),
	}
}

func (m *LocalLockManager) normalizeLocked(now time.Time) {
	today := now.UTC().Format("2006-01-02")
	if m.dailyDateUTC != today {
		m.dailyDateUTC = today
		m.dailyCount = 0
	}

	if m.active != nil && !now.Before(m.active.expiresAt) {
		endedAt := m.active.expiresAt
		m.active = nil
		cooldownEnd := endedAt.Add(CooldownDuration)
		if cooldownEnd.After(m.cooldownUntil) {
			m.cooldownUntil = cooldownEnd
		}
	}
}

func (m *LocalLockManager) StartJob(req LoadTestRequest) (ActiveJob, error) {
	m.mu.Lock()
	defer m.mu.Unlock()

	now := m.nowFn().UTC()
	m.normalizeLocked(now)

	if m.active != nil {
		return ActiveJob{}, ErrJobAlreadyRunning
	}
	if m.dailyCount >= MaxRunsPerDay {
		return ActiveJob{}, ErrDailyLimitReached
	}
	if now.Before(m.cooldownUntil) {
		return ActiveJob{}, ErrCooldownActive
	}

	expectedEnd := now.Add(time.Duration(req.DurationSec) * time.Second)
	watchdogDeadline := now.Add(WatchdogSec * time.Second)
	job := ActiveJob{
		JobID:               randomHexID("k6"),
		RPS:                 req.RPS,
		DurationSec:         req.DurationSec,
		MaxVUs:              req.MaxVUs,
		StartedUTC:          now.Format(time.RFC3339),
		ExpectedEndUTC:      expectedEnd.Format(time.RFC3339),
		WatchdogDeadlineUTC: watchdogDeadline.Format(time.RFC3339),
		expiresAt:           expectedEnd,
	}

	m.active = &job
	m.dailyCount++
	return job, nil
}

func (m *LocalLockManager) StopActiveJob() (bool, time.Time) {
	m.mu.Lock()
	defer m.mu.Unlock()

	now := m.nowFn().UTC()
	m.normalizeLocked(now)

	if m.active == nil {
		return false, m.cooldownUntil
	}

	m.active = nil
	cooldownEnd := now.Add(CooldownDuration)
	if cooldownEnd.After(m.cooldownUntil) {
		m.cooldownUntil = cooldownEnd
	}
	return true, m.cooldownUntil
}

func (m *LocalLockManager) Status() LockStatus {
	m.mu.Lock()
	defer m.mu.Unlock()

	now := m.nowFn().UTC()
	m.normalizeLocked(now)

	var activeCopy *ActiveJob
	if m.active != nil {
		cp := *m.active
		activeCopy = &cp
	}

	cooldownSec := 0
	if now.Before(m.cooldownUntil) {
		cooldownSec = int(m.cooldownUntil.Sub(now).Seconds())
		if cooldownSec < 1 {
			cooldownSec = 1
		}
	}

	return LockStatus{
		ActiveJob:            activeCopy,
		CooldownRemainingSec: cooldownSec,
		DailyRunsUsed:        m.dailyCount,
		DailyRunsLimit:       MaxRunsPerDay,
	}
}

func NewHandler(cfg Config, auth Authorizer, router TrafficRouter, locks LockManager) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", handleHealthz())
	mux.HandleFunc("/control/status", handleStatus(cfg, router, locks))
	mux.HandleFunc("/control/traffic", requireAuth(auth, handleTrafficShift(router)))
	mux.HandleFunc("/control/rollback", requireAuth(auth, handleRollback(router)))
	mux.HandleFunc("/control/load-test/start", requireAuth(auth, handleStartLoadTest(locks)))
	mux.HandleFunc("/control/load-test/stop", requireAuth(auth, handleStopLoadTest(locks)))

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		setCORSHeaders(w, cfg.CORSAllowedOrigin)
		w.Header().Set("Content-Type", "application/json; charset=utf-8")

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}

		_, pattern := mux.Handler(r)
		if pattern == "" {
			writeJSON(w, http.StatusNotFound, map[string]any{
				"error_code": "NOT_FOUND",
				"message":    "route not found",
			})
			return
		}

		mux.ServeHTTP(w, r)
	})
}

func requireAuth(auth Authorizer, next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeJSON(w, http.StatusMethodNotAllowed, map[string]any{
				"error_code": "METHOD_NOT_ALLOWED",
				"message":    "POST is required",
			})
			return
		}

		if err := auth.Authorize(r); err != nil {
			status := http.StatusUnauthorized
			code := "UNAUTHORIZED"
			if errors.Is(err, ErrForbidden) {
				status = http.StatusForbidden
				code = "FORBIDDEN"
			}
			writeJSON(w, status, map[string]any{
				"error_code": code,
				"message":    err.Error(),
			})
			return
		}

		next(w, r)
	}
}

func handleHealthz() http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error_code": "METHOD_NOT_ALLOWED"})
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{"status": "ok", "service": "control-api"})
	}
}

func handleStatus(cfg Config, router TrafficRouter, locks LockManager) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			writeJSON(w, http.StatusMethodNotAllowed, map[string]any{"error_code": "METHOD_NOT_ALLOWED"})
			return
		}
		ls := locks.Status()
		writeJSON(w, http.StatusOK, map[string]any{
			"mode":                   cfg.ControlMode,
			"configured_weights":     router.GetWeights(),
			"active_job":             ls.ActiveJob,
			"cooldown_remaining_sec": ls.CooldownRemainingSec,
			"daily_runs_used":        ls.DailyRunsUsed,
			"daily_runs_limit":       ls.DailyRunsLimit,
			"limits": map[string]any{
				"max_rps":          MaxRPS,
				"max_duration_sec": MaxDurationSec,
				"max_vus":          MaxVUs,
				"watchdog_sec":     WatchdogSec,
				"cooldown_sec":     int(CooldownDuration.Seconds()),
				"max_runs_per_day": MaxRunsPerDay,
			},
		})
	}
}

func handleTrafficShift(router TrafficRouter) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			CandidatePct *int `json:"candidate_pct"`
		}
		if err := decodeStrictJSON(w, r, &req); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{
				"error_code": "INVALID_TRAFFIC_REQUEST",
				"message":    err.Error(),
			})
			return
		}
		if req.CandidatePct == nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{
				"error_code": "INVALID_TRAFFIC_REQUEST",
				"message":    "candidate_pct is required",
			})
			return
		}

		weights, err := router.ShiftCandidate(*req.CandidatePct)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{
				"error_code": "INVALID_TRAFFIC_WEIGHT",
				"message":    err.Error(),
			})
			return
		}

		writeJSON(w, http.StatusOK, map[string]any{
			"status":             "updated",
			"configured_weights": weights,
		})
	}
}

// handleRollback always succeeds for authorized operators, even while load tests or cooldown are active.
func handleRollback(router TrafficRouter) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		weights, err := router.Rollback()
		if err != nil {
			writeJSON(w, http.StatusInternalServerError, map[string]any{
				"error_code": "ROLLBACK_FAILED",
				"message":    err.Error(),
			})
			return
		}

		writeJSON(w, http.StatusOK, map[string]any{
			"status":             "rolled_back",
			"configured_weights": weights,
		})
	}
}

func handleStartLoadTest(locks LockManager) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		var req LoadTestRequest
		if err := decodeStrictJSON(w, r, &req); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{
				"error_code": "INVALID_LOAD_TEST_PARAMS",
				"message":    err.Error(),
			})
			return
		}

		if err := validateLoadTestRequest(req); err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{
				"error_code": "LOAD_LIMIT_EXCEEDED",
				"message":    err.Error(),
			})
			return
		}

		job, err := locks.StartJob(req)
		if err != nil {
			switch {
			case errors.Is(err, ErrJobAlreadyRunning):
				writeJSON(w, http.StatusConflict, map[string]any{
					"error_code": "JOB_ALREADY_RUNNING",
					"message":    err.Error(),
				})
			case errors.Is(err, ErrCooldownActive):
				writeJSON(w, http.StatusTooManyRequests, map[string]any{
					"error_code": "COOLDOWN_ACTIVE",
					"message":    err.Error(),
				})
			case errors.Is(err, ErrDailyLimitReached):
				writeJSON(w, http.StatusTooManyRequests, map[string]any{
					"error_code": "DAILY_CAP_REACHED",
					"message":    err.Error(),
				})
			default:
				writeJSON(w, http.StatusInternalServerError, map[string]any{
					"error_code": "START_FAILED",
					"message":    err.Error(),
				})
			}
			return
		}

		writeJSON(w, http.StatusAccepted, map[string]any{
			"status": "started",
			"job":    job,
		})
	}
}

func handleStopLoadTest(locks LockManager) http.HandlerFunc {
	return func(w http.ResponseWriter, _ *http.Request) {
		stopped, cooldownUntil := locks.StopActiveJob()
		state := "already_idle"
		if stopped {
			state = "stopped"
		}
		var cooldownStr string
		if !cooldownUntil.IsZero() {
			cooldownStr = cooldownUntil.UTC().Format(time.RFC3339)
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"status":             state,
			"cooldown_until_utc": cooldownStr,
		})
	}
}

func validateLoadTestRequest(req LoadTestRequest) error {
	if req.RPS < 1 || req.RPS > MaxRPS {
		return fmt.Errorf("rps must be between 1 and %d", MaxRPS)
	}
	if req.DurationSec < 1 || req.DurationSec > MaxDurationSec {
		return fmt.Errorf("duration_sec must be between 1 and %d", MaxDurationSec)
	}
	if req.MaxVUs < 1 || req.MaxVUs > MaxVUs {
		return fmt.Errorf("max_vus must be between 1 and %d", MaxVUs)
	}
	if req.Retries != 0 {
		return errors.New("retries must be 0")
	}
	return nil
}

func decodeStrictJSON(w http.ResponseWriter, r *http.Request, dst any) error {
	if r.Body == nil {
		return errors.New("request body is required")
	}
	limited := http.MaxBytesReader(w, r.Body, maxBodyBytes)
	defer limited.Close()

	dec := json.NewDecoder(limited)
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return fmt.Errorf("invalid JSON payload: %v", err)
	}
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		return errors.New("unexpected trailing data in JSON payload")
	}
	return nil
}

func setCORSHeaders(w http.ResponseWriter, origin string) {
	h := w.Header()
	h.Set("Access-Control-Allow-Origin", origin)
	h.Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
	h.Set("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Operator-Role")
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.WriteHeader(status)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(payload)
}

func randomHexID(prefix string) string {
	var b [6]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("%s_%d", prefix, time.Now().UnixNano())
	}
	return prefix + "_" + hex.EncodeToString(b[:])
}
