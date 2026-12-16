package server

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
	"time"
)

const (
	// ProductSKU is the single hardcoded product SKU for the stateless checkout sandbox.
	ProductSKU = "LIVEOPS-PASS-01"
	// ProductName is the fixed product title returned by /product.
	ProductName = "LiveOps Flash Workshop Pass"
	// ProductPriceTHB is the integer unit price in Thai Baht.
	ProductPriceTHB = 490
	// ProductCurrency is the fixed currency code.
	ProductCurrency = "THB"
	// MaxQuantity caps a single stateless checkout request.
	MaxQuantity = 5

	maxCheckoutBodyBytes = 4096
)

// Config defines runtime identity and controlled fault settings for demo-api.
type Config struct {
	ReleaseVersion        string
	ReleaseChannel        string
	GitCommit             string
	RuntimeEnv            string
	ExecutedVersion       string
	FaultInjectionEnabled bool
	OperatorTestHeader    string
	OperatorTestToken     string
	CORSAllowedOrigin     string
}

// LoadConfigFromEnv merges process environment variables over build-time defaults.
func LoadConfigFromEnv(defaults Config) Config {
	cfg := defaults

	if v := strings.TrimSpace(os.Getenv("RELEASE_VERSION")); v != "" {
		cfg.ReleaseVersion = v
	}
	if cfg.ReleaseVersion == "" {
		cfg.ReleaseVersion = "v1.0.0-stable"
	}

	if v := strings.TrimSpace(os.Getenv("RELEASE_CHANNEL")); v != "" {
		cfg.ReleaseChannel = v
	}
	if cfg.ReleaseChannel == "" {
		cfg.ReleaseChannel = "stable"
	}

	if v := strings.TrimSpace(os.Getenv("GIT_COMMIT")); v != "" {
		cfg.GitCommit = v
	}
	if cfg.GitCommit == "" {
		cfg.GitCommit = "dev-local"
	}

	if v := strings.TrimSpace(os.Getenv("RUNTIME_ENV")); v != "" {
		cfg.RuntimeEnv = v
	} else if cfg.RuntimeEnv == "" {
		if strings.TrimSpace(os.Getenv("AWS_LAMBDA_FUNCTION_NAME")) != "" {
			cfg.RuntimeEnv = "aws-lambda"
		} else {
			cfg.RuntimeEnv = "local"
		}
	}

	if v := strings.TrimSpace(os.Getenv("AWS_LAMBDA_FUNCTION_VERSION")); v != "" {
		cfg.ExecutedVersion = v
	} else if v := strings.TrimSpace(os.Getenv("EXECUTED_VERSION")); v != "" {
		cfg.ExecutedVersion = v
	} else if cfg.ExecutedVersion == "" {
		cfg.ExecutedVersion = cfg.ReleaseVersion
	}

	if v := strings.TrimSpace(os.Getenv("FAULT_INJECTION_ENABLED")); v != "" {
		cfg.FaultInjectionEnabled = strings.EqualFold(v, "true")
	}

	if v := strings.TrimSpace(os.Getenv("OPERATOR_TEST_HEADER")); v != "" {
		cfg.OperatorTestHeader = v
	}
	if cfg.OperatorTestHeader == "" {
		cfg.OperatorTestHeader = "X-LiveOps-Fault-Mode"
	}

	if v := os.Getenv("OPERATOR_TEST_TOKEN"); v != "" {
		cfg.OperatorTestToken = v
	}

	if v := strings.TrimSpace(os.Getenv("CORS_ALLOWED_ORIGIN")); v != "" {
		cfg.CORSAllowedOrigin = v
	}
	if cfg.CORSAllowedOrigin == "" {
		cfg.CORSAllowedOrigin = "*"
	}

	return cfg
}

// FailureCapable enforces defense-in-depth so stable builds can never enter the fault path.
func (c Config) FailureCapable() bool {
	return strings.EqualFold(strings.TrimSpace(c.ReleaseChannel), "candidate") && c.FaultInjectionEnabled
}

type checkoutRequest struct {
	SKU      string `json:"sku"`
	Quantity int    `json:"quantity"`
}

// NewHandler constructs the HTTP router for demo-api with standard response headers.
func NewHandler(cfg Config) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", handleHealthz(cfg))
	mux.HandleFunc("/readyz", handleReadyz(cfg))
	mux.HandleFunc("/version", handleVersion(cfg))
	mux.HandleFunc("/product", handleProduct(cfg))
	mux.HandleFunc("/checkout", handleCheckout(cfg))
	mux.HandleFunc("/test/checkout", handleCheckout(cfg))

	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		reqID := resolveRequestID(r.Header.Get("X-Request-Id"))
		setStandardHeaders(w, cfg, reqID)

		if r.Method == http.MethodOptions {
			w.WriteHeader(http.StatusNoContent)
			return
		}

		// Attach normalized request ID onto header for downstream handlers.
		r.Header.Set("X-Request-Id", reqID)
		_, pattern := mux.Handler(r)
		if pattern == "" {
			writeJSON(w, http.StatusNotFound, map[string]any{
				"status":     "not_found",
				"error_code": "NOT_FOUND",
				"message":    "route not found",
				"request_id": reqID,
			})
			return
		}

		mux.ServeHTTP(w, r)
	})
}

func handleHealthz(cfg Config) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			writeMethodNotAllowed(w, r, cfg)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"status": "ok",
		})
	}
}

func handleReadyz(cfg Config) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			writeMethodNotAllowed(w, r, cfg)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"status":  "ready",
			"release": cfg.ReleaseVersion,
			"commit":  cfg.GitCommit,
		})
	}
}

func handleVersion(cfg Config) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			writeMethodNotAllowed(w, r, cfg)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"service":          "demo-api",
			"release":          cfg.ReleaseVersion,
			"commit":           cfg.GitCommit,
			"runtime":          cfg.RuntimeEnv,
			"executed_version": cfg.ExecutedVersion,
			"failure_capable":  cfg.FailureCapable(),
		})
	}
}

func handleProduct(cfg Config) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			writeMethodNotAllowed(w, r, cfg)
			return
		}
		writeJSON(w, http.StatusOK, map[string]any{
			"sku":            ProductSKU,
			"name":           ProductName,
			"unit_price_thb": ProductPriceTHB,
			"currency":       ProductCurrency,
			"max_quantity":   MaxQuantity,
			"release":        cfg.ReleaseVersion,
			"commit":         cfg.GitCommit,
		})
	}
}

func handleCheckout(cfg Config) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodPost {
			writeMethodNotAllowed(w, r, cfg)
			return
		}

		start := time.Now()
		reqID := r.Header.Get("X-Request-Id")

		req, err := decodeCheckoutRequest(w, r)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{
				"status":      "invalid_request",
				"error_code":  "INVALID_CHECKOUT_INPUT",
				"message":     err.Error(),
				"release":     cfg.ReleaseVersion,
				"commit":      cfg.GitCommit,
				"request_id":  reqID,
				"duration_ms": elapsedMillis(start),
			})
			return
		}

		nowUTC := time.Now().UTC().Format(time.RFC3339Nano)
		if shouldInjectCandidateFault(r, cfg) {
			writeJSON(w, http.StatusInternalServerError, map[string]any{
				"status":           "failed",
				"error_code":       "CHECKOUT_CANDIDATE_FAULT",
				"message":          "Controlled candidate checkout fault triggered by authorized operator test probe",
				"release":          cfg.ReleaseVersion,
				"commit":           cfg.GitCommit,
				"executed_version": cfg.ExecutedVersion,
				"runtime":          cfg.RuntimeEnv,
				"request_id":       reqID,
				"timestamp_utc":    nowUTC,
				"duration_ms":      elapsedMillis(start),
			})
			return
		}

		writeJSON(w, http.StatusOK, map[string]any{
			"status":           "approved",
			"order_id":         randomHexID("ord"),
			"sku":              req.SKU,
			"quantity":         req.Quantity,
			"total_thb":        req.Quantity * ProductPriceTHB,
			"currency":         ProductCurrency,
			"release":          cfg.ReleaseVersion,
			"commit":           cfg.GitCommit,
			"executed_version": cfg.ExecutedVersion,
			"runtime":          cfg.RuntimeEnv,
			"request_id":       reqID,
			"timestamp_utc":    nowUTC,
			"duration_ms":      elapsedMillis(start),
		})
	}
}

func decodeCheckoutRequest(w http.ResponseWriter, r *http.Request) (checkoutRequest, error) {
	if r.Body == nil {
		return checkoutRequest{}, errors.New("request body is required")
	}

	limited := http.MaxBytesReader(w, r.Body, maxCheckoutBodyBytes)
	defer limited.Close()

	dec := json.NewDecoder(limited)
	dec.DisallowUnknownFields()

	var req checkoutRequest
	if err := dec.Decode(&req); err != nil {
		return checkoutRequest{}, fmt.Errorf("invalid JSON checkout payload: %v", err)
	}

	// Ensure no trailing JSON objects or garbage follow the first JSON value.
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		return checkoutRequest{}, errors.New("unexpected trailing data in JSON payload")
	}

	if req.SKU != ProductSKU {
		return checkoutRequest{}, fmt.Errorf("unsupported sku; expected %s", ProductSKU)
	}
	if req.Quantity < 1 || req.Quantity > MaxQuantity {
		return checkoutRequest{}, fmt.Errorf("quantity must be between 1 and %d for sku %s", MaxQuantity, ProductSKU)
	}

	return req, nil
}

func shouldInjectCandidateFault(r *http.Request, cfg Config) bool {
	if !cfg.FailureCapable() {
		return false
	}

	faultHeader := strings.TrimSpace(r.Header.Get(cfg.OperatorTestHeader))
	if !strings.EqualFold(faultHeader, "checkout-500") {
		return false
	}

	if cfg.OperatorTestToken == "" {
		return false
	}

	providedToken := r.Header.Get("X-LiveOps-Test-Token")
	return subtle.ConstantTimeCompare([]byte(providedToken), []byte(cfg.OperatorTestToken)) == 1
}

func setStandardHeaders(w http.ResponseWriter, cfg Config, reqID string) {
	h := w.Header()
	h.Set("Content-Type", "application/json; charset=utf-8")
	h.Set("X-Request-Id", reqID)
	h.Set("X-Release-Version", cfg.ReleaseVersion)
	h.Set("X-Git-Commit", cfg.GitCommit)
	h.Set("X-Runtime-Env", cfg.RuntimeEnv)
	h.Set("X-Executed-Version", cfg.ExecutedVersion)

	h.Set("Access-Control-Allow-Origin", cfg.CORSAllowedOrigin)
	h.Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
	h.Set("Access-Control-Allow-Headers", "Content-Type, X-Request-Id, X-LiveOps-Fault-Mode, X-LiveOps-Test-Token")
	h.Set("Access-Control-Expose-Headers", "X-Request-Id, X-Release-Version, X-Git-Commit, X-Runtime-Env, X-Executed-Version")
}

func writeMethodNotAllowed(w http.ResponseWriter, r *http.Request, cfg Config) {
	writeJSON(w, http.StatusMethodNotAllowed, map[string]any{
		"status":     "method_not_allowed",
		"error_code": "METHOD_NOT_ALLOWED",
		"message":    fmt.Sprintf("method %s is not allowed for %s", r.Method, r.URL.Path),
		"release":    cfg.ReleaseVersion,
		"request_id": r.Header.Get("X-Request-Id"),
	})
}

func writeJSON(w http.ResponseWriter, statusCode int, payload any) {
	w.WriteHeader(statusCode)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)
	_ = enc.Encode(payload)
}

func resolveRequestID(incoming string) string {
	trimmed := strings.TrimSpace(incoming)
	if isValidRequestID(trimmed) {
		return trimmed
	}
	return randomHexID("req")
}

func isValidRequestID(s string) bool {
	if len(s) == 0 || len(s) > 64 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		isAlphaNum := (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9')
		if !isAlphaNum && c != '.' && c != '_' && c != '-' {
			return false
		}
	}
	return true
}

func randomHexID(prefix string) string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		return fmt.Sprintf("%s_%d", prefix, time.Now().UnixNano())
	}
	return prefix + "_" + hex.EncodeToString(b[:])
}

func elapsedMillis(start time.Time) float64 {
	return float64(time.Since(start).Microseconds()) / 1000.0
}
