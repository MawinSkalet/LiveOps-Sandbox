import type { RuntimeMode, TargetRevision } from '../lib/types';

interface OperatorControlPanelProps {
  mode: RuntimeMode;
  target: TargetRevision;
  operatorToken: string;
  onOperatorTokenChange: (token: string) => void;
  busy: boolean;
  onProbeFault: (probeTarget: TargetRevision) => void;
  onTestSpoofedPublic: () => void;
  onClearSamples: () => void;
  sampleCount: number;
}

export function OperatorControlPanel({
  mode,
  target,
  operatorToken,
  onOperatorTokenChange,
  busy,
  onProbeFault,
  onTestSpoofedPublic,
  onClearSamples,
  sampleCount,
}: OperatorControlPanelProps) {
  return (
    <article className="card" aria-label="Operator Control Plane">
      <div className="panel-head">
        <h2 className="panel-title">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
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
        <div className="empty-state">
          Operator fault probes, traffic shifting, and load tests are disabled while AWS is offline.
          Switch to <strong>Local Live</strong> to test the local candidate fault boundary.
        </div>
      ) : (
        <div>
          <div className="field-group">
            <label htmlFor="operator-token-input" className="field-label">
              Local Operator Test Token (<code className="mono">X-LiveOps-Test-Token</code>)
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
            <button
              type="button"
              disabled={busy}
              onClick={onTestSpoofedPublic}
            >
              Test Spoofed Public Header on {target} (200)
            </button>
            <button
              type="button"
              disabled={busy || sampleCount === 0}
              onClick={onClearSamples}
            >
              Clear Samples ({sampleCount})
            </button>
          </div>

          <div className="sub-box mono" style={{ fontSize: '12px', marginBottom: 0 }}>
            <div style={{ fontWeight: 700, marginBottom: '4px' }}>Phase 1C/1D AWS Guardrails (Pending)</div>
            <div style={{ color: 'var(--text-muted)' }}>
              AWS Lambda weighted alias shifting (10%/50%/100%), Cognito MFA + JWT validation, and bounded ECS Fargate k6 triggers (20 RPS, 90s, 5m DynamoDB cooldown) connect via <code className="mono">apps/control-api</code> in Phase 1C.
            </div>
          </div>
        </div>
      )}
    </article>
  );
}
