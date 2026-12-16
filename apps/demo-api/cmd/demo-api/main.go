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

	"github.com/MawinSkalet/LiveOps-Sandbox/apps/demo-api/internal/server"
)

var (
	defaultRelease      = "v1.0.0-stable"
	defaultChannel      = "stable"
	defaultCommit       = "dev-local"
	defaultFaultEnabled = "false"
)

func main() {
	cfg := server.LoadConfigFromEnv(server.Config{
		ReleaseVersion:        defaultRelease,
		ReleaseChannel:        defaultChannel,
		GitCommit:             defaultCommit,
		FaultInjectionEnabled: strings.EqualFold(defaultFaultEnabled, "true"),
	})

	port := strings.TrimSpace(os.Getenv("PORT"))
	if port == "" {
		port = strings.TrimSpace(os.Getenv("DEMO_API_PORT"))
	}
	if port == "" {
		port = "8080"
	}

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           server.NewHandler(cfg),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      10 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	logEvent("server_starting", map[string]any{
		"port":            port,
		"release":         cfg.ReleaseVersion,
		"channel":         cfg.ReleaseChannel,
		"commit":          cfg.GitCommit,
		"runtime":         cfg.RuntimeEnv,
		"failure_capable": cfg.FailureCapable(),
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
			logEvent("server_error", map[string]any{"error": err.Error()})
			os.Exit(1)
		}
	case <-sigCtx.Done():
		logEvent("server_stopping", map[string]any{"release": cfg.ReleaseVersion})
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := srv.Shutdown(ctx); err != nil {
			logEvent("server_shutdown_error", map[string]any{"error": err.Error()})
			os.Exit(1)
		}
		logEvent("server_stopped", map[string]any{"release": cfg.ReleaseVersion})
	}
}

func logEvent(event string, fields map[string]any) {
	entry := map[string]any{
		"timestamp_utc": time.Now().UTC().Format(time.RFC3339),
		"service":       "demo-api",
		"event":         event,
	}
	for k, v := range fields {
		entry[k] = v
	}
	b, _ := json.Marshal(entry)
	_, _ = os.Stdout.Write(append(b, '\n'))
}
