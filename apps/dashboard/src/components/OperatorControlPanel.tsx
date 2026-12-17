import type { ControlActionResult, ControlStatusSnapshot } from '../lib/controlApi';
import type { RuntimeMode, TargetRevision } from '../lib/types';

interface OperatorControlPanelProps {
  mode: RuntimeMode;
  target: TargetRevision;
  operatorToken: string;
  onOperatorTokenChange: (token: string) => void;
  controlToken: string;
  onControlTokenChange: (token: string) => void;
  controlStatus: ControlStatusSnapshot | null;
  controlResult: ControlActionResult | null;
  controlError: string | null;
  busy: boolean;
  onProbeFault: (probeTarget: TargetRevision) => void;
  onTestSpoofedPublic: () => void;
  onClearSamples: () => void;
  onRefreshControlStatus: () => void;
  onShiftCanary: () => void;
  onRollback: () => void;
  onStartLoadTest: () => void;
  onStopLoadTest: () => void;
  onTestUnauthorized: () => void;
  sampleCount: number;
}

export function OperatorControlPanel({
  mode,
  target,
  operatorToken,
  onOperatorTokenChange,
  controlToken,
  onControlTokenChange,
  controlStatus,
  controlResult,
  controlError,
  busy,
  onProbeFault,
  onTestSpoofedPublic,
  onClearSamples,
  onRefreshControlStatus,
  onShiftCanary,
  onRollback,
  onStartLoadTest,
  onStopLoadTest,
  onTestUnauthorized,
  sampleCount,
}: OperatorControlPanelProps) {
  return (
    <article className="card" aria-label="Operator Control Plane">
      <div className="panel-head">
        <h2 className="panel-title">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
            <rect x="3" y="11" width="18" height="11" rx="2" ry="2" />
            <path d="M7 11V7a5 5 0 0 1 10 0v4" />
          </svg>
          Operator Control Boundary
        </h2>
        <span className={`pill mono ${mode === 'offline' ? '' : 'pill-info'}`}>
          {mode === 'offline' ? 'Locked · Offline' : 'Local Token Auth'}
        </span>
      </div>

      {mode === 'offline' ? (
        <div>
          <div className="empty-state">
            Operator fault probes, traffic shifting, and load tests are disabled while AWS is offline.
            Switch to <strong>Local Live</strong> to test the local candidate fault boundary and <code className="mono">apps/control-api</code>.
          </div>

          <div className="guardrail-list">
            <div className="guardrail-item">
              <div className="guardrail-title">1. Public Fault-Header Stripping</div>
              <div className="guardrail-desc">
                API Gateway removes <code className="mono">X-LiveOps-Fault-Mode</code> and <code className="mono">X-LiveOps-Test-Token</code> on public <code className="mono">POST /checkout</code> so visitors always receive HTTP 200.
              </div>
            </div>
            <div className="guardrail-item">
              <div className="guardrail-title">2. Cognito TOTP MFA + Operator JWT</div>
              <div className="guardrail-desc">
                Privileged probes (<code className="mono">POST /test/checkout</code>) and traffic mutations reject anonymous callers with <code className="mono">HTTP 401</code>.
              </div>
            </div>
            <div className="guardrail-item">
              <div className="guardrail-title">3. Atomic DynamoDB Cooldown &amp; Rollback Safety</div>
              <div className="guardrail-desc">
                Bounded load jobs enforce a 5-minute cooldown and daily quota lock while keeping emergency <code className="mono">Rollback</code> unlocked at all times.
              </div>
            </div>
          </div>
        </div>
      ) : (
        <div>
          <div className="field-group">
            <label htmlFor="operator-token-input" className="field-label">
              Fault Probe Header Token (<code className="mono">X-LiveOps-Test-Token</code>)
            </label>
            <input
              id="operator-token-input"
              type="password"
              className="text-input"
              placeholder="Enter local-dev-operator-token"
              value={operatorToken}
              onChange={(e) => onOperatorTokenChange(e.target.value)}
            />
          </div>

          <div className="button-row">
            <button
              type="button"
              className="btn-danger"
              disabled={busy}
              onClick={() => onProbeFault('candidate')}
            >
              Probe Candidate Fault (500)
            </button>
            <button
              type="button"
              className="btn-success"
              disabled={busy}
              onClick={() => onProbeFault('stable')}
            >
              Probe Stable Target (200)
            </button>
          </div>

          <div className="button-row">
            <button type="button" disabled={busy} onClick={onTestSpoofedPublic}>
              Test Spoofed Public Header on {target} (200)
            </button>
            <button type="button" disabled={busy || sampleCount === 0} onClick={onClearSamples}>
              Clear Samples ({sampleCount})
            </button>
          </div>

          <div className="sub-box">
            <div className="panel-head" style={{ marginBottom: '10px' }}>
              <span className="section-subtitle mono">
                Control Plane (apps/control-api :8083)
              </span>
              <button type="button" disabled={busy} onClick={onRefreshControlStatus}>
                Refresh Status
              </button>
            </div>

            <div className="field-group">
              <label htmlFor="control-bearer-input" className="field-label">
                Control Bearer Token (<code className="mono">Authorization: Bearer ...</code>)
              </label>
              <input
                id="control-bearer-input"
                type="password"
                className="text-input"
                placeholder="Enter local-dev-control-token"
                value={controlToken}
                onChange={(e) => onControlTokenChange(e.target.value)}
              />
            </div>

            <div className="kv-card mono" style={{ fontSize: '0.8125rem', marginBottom: '12px' }}>
              {controlStatus ? (
                <div className="break-anywhere">
                  Weight: {controlStatus.configured_weights.stable_pct}% / {controlStatus.configured_weights.candidate_pct}% · Lock:{' '}
                  {controlStatus.active_job ? `Running (${controlStatus.active_job.job_id})` : 'Idle'} · Cooldown:{' '}
                  {controlStatus.cooldown_remaining_sec > 0 ? `${controlStatus.cooldown_remaining_sec}s` : 'Ready'} · Daily Runs:{' '}
                  {controlStatus.daily_runs_used}/{controlStatus.daily_runs_limit}
                </div>
              ) : (
                <div className="break-anywhere">
                  Status not queried yet (start stack via <code className="mono">make local-up</code> and click Refresh Status).
                </div>
              )}
            </div>

            <div className="button-row">
              <button type="button" disabled={busy} onClick={onShiftCanary}>
                Shift 90/10 Canary
              </button>
              <button type="button" className="btn-success" disabled={busy} onClick={onRollback}>
                Rollback -&gt; 100% Stable
              </button>
              <button type="button" className="btn-primary" disabled={busy} onClick={onStartLoadTest}>
                Start Bounded k6 (20 RPS / 90s)
              </button>
              <button type="button" className="btn-danger" disabled={busy} onClick={onStopLoadTest}>
                Emergency Stop
              </button>
              <button type="button" disabled={busy} onClick={onTestUnauthorized}>
                Test Unauthorized (401)
              </button>
            </div>

            {controlError && <div className="error-banner mono" style={{ marginBottom: 0 }}>{controlError}</div>}

            {controlResult && (
              <div
                className={`${controlResult.httpStatus >= 400 ? 'error-banner' : 'info-banner'} mono`}
                style={{ marginBottom: 0 }}
              >
                HTTP {controlResult.httpStatus} ·{' '}
                {String(controlResult.body.error_code ?? controlResult.body.status ?? 'ok')}
                {controlResult.body.message ? ` — ${String(controlResult.body.message)}` : ''}
              </div>
            )}
          </div>
        </div>
      )}
    </article>
  );
}
