package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/MawinSkalet/LiveOps-Sandbox/apps/control-api/internal/control"
)

func main() {
	cfg := control.LoadConfigFromEnv()

	port := strings.TrimSpace(os.Getenv("PORT"))
	if port == "" {
		port = strings.TrimSpace(os.Getenv("CONTROL_API_PORT"))
	}
	if port == "" {
		port = "8083"
	}

	nowFn := func() time.Time { return time.Now().UTC() }
	auth := control.NewBearerTokenAuthorizer(cfg.OperatorBearerToken)
	router := control.NewLocalTrafficRouter(nowFn)
	locks := control.NewLocalLockManager(nowFn)

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           control.NewHandler(cfg, auth, router, locks),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	logEvent("control_api_starting", map[string]any{
		"port": port,
		"mode": cfg.ControlMode,
	})

	errCh := make(chan error, 1)
	go func() {
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			errCh <- err
		}
		close(errCh)
	}()

	sigCtx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	select {
	case err := <-errCh:
		if err != nil {
			logEvent("control_api_error", map[string]any{"error": err.Error()})
			os.Exit(1)
		}
	case <-sigCtx.Done():
		logEvent("control_api_stopping", nil)
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := srv.Shutdown(ctx); err != nil {
			logEvent("control_api_shutdown_error", map[string]any{"error": err.Error()})
			os.Exit(1)
		}
		logEvent("control_api_stopped", nil)
	}
}

func logEvent(event string, fields map[string]any) {
	entry := map[string]any{
		"timestamp_utc": time.Now().UTC().Format(time.RFC3339),
		"service":       "control-api",
		"event":         event,
	}
	for k, v := range fields {
		entry[k] = v
	}
	b, _ := json.Marshal(entry)
	_, _ = os.Stdout.Write(append(b, '\n'))
}
