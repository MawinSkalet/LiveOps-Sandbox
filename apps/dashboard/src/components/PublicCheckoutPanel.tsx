import { LOCAL_API_URLS, PRODUCT_CATALOG } from '../lib/api';
import type { CheckoutSample, RecordedEvidence, RuntimeMode, TargetRevision } from '../lib/types';

interface PublicCheckoutPanelProps {
  mode: RuntimeMode;
  target: TargetRevision;
  onTargetChange: (target: TargetRevision) => void;
  quantity: number;
  onQuantityChange: (qty: number) => void;
  busy: boolean;
  errorMsg: string | null;
  lastSample: CheckoutSample | null;
  recorded: RecordedEvidence | null;
  onSendCheckout: () => void;
  onSendInvalid: () => void;
}

export function PublicCheckoutPanel({
  mode,
  target,
  onTargetChange,
  quantity,
  onQuantityChange,
  busy,
  errorMsg,
  lastSample,
  recorded,
  onSendCheckout,
  onSendInvalid,
}: PublicCheckoutPanelProps) {
  return (
    <article className="card" aria-label="Public Visitor Checkout Panel">
      <div className="panel-head">
        <h2 className="panel-title">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
            <circle cx="9" cy="21" r="1" />
            <circle cx="20" cy="21" r="1" />
            <path d="M1 1h4l2.68 13.39a2 2 0 0 0 2 1.61h9.72a2 2 0 0 0 2-1.61L23 6H6" />
          </svg>
          Public Visitor Checkout
        </h2>
        <span className="pill pill-success mono">POST /checkout · No Auth</span>
      </div>

      <div className="sub-box">
        <div className="product-summary">
          <div>
            <div className="product-title">{PRODUCT_CATALOG.name}</div>
            <div className="product-meta mono">
              SKU: {PRODUCT_CATALOG.sku} · Stateless Sandbox · Max {PRODUCT_CATALOG.maxQuantity}
            </div>
          </div>
          <div className="product-price mono">
            {PRODUCT_CATALOG.unitPriceThb} {PRODUCT_CATALOG.currency}
          </div>
        </div>
      </div>

      {mode === 'offline' ? (
        <div>
          <div className="info-banner">
            <strong>Offline Portfolio View:</strong>{' '}
            {recorded?.aws_session
              ? `Showing verified Phase 1D AWS Lambda evidence (AWS currently Offline, ${recorded.aws_active_resources} active session resources).`
              : 'Live API calls are disabled. Showing verified Phase 1A local evidence only.'}
          </div>

          {recorded?.aws_session && (
            <div className="sub-box">
              <div className="panel-head" style={{ marginBottom: '10px' }}>
                <h3 className="section-subtitle">
                  Verified AWS Lambda Session ({recorded.aws_session.session_id})
                </h3>
                <span className="pill pill-success mono">{recorded.aws_session.region} · Teardown Clean</span>
              </div>

              <div className="kv-grid">
                <div className="kv-card">
                  <div className="kv-label">UTC Session Window</div>
                  <div className="kv-val mono">{recorded.aws_session.utc_window}</div>
                </div>
                <div className="kv-card">
                  <div className="kv-label">Published Versions</div>
                  <div className="kv-val mono">
                    Stable v{recorded.aws_session.stable_version} / Candidate v{recorded.aws_session.candidate_version}
                  </div>
                </div>
              </div>

              <div className="status-row">
                <span className="pill pill-success mono">Public Spoof: HTTP {recorded.aws_session.public_spoof_status}</span>
                <span className="pill pill-info mono">Anon /test/checkout: HTTP {recorded.aws_session.anonymous_test_status}</span>
                <span className="pill pill-success mono">
                  Cognito MFA: {recorded.aws_session.cognito_mfa_verified ? 'Verified' : 'Unverified'}
                </span>
              </div>

              <div className="link-chips">
                <a className="link-chip" href={recorded.aws_session.deploy_workflow_url} target="_blank" rel="noreferrer">
                  Deploy Run
                </a>
                <a className="link-chip" href={recorded.aws_session.teardown_workflow_url} target="_blank" rel="noreferrer">
                  Teardown Run
                </a>
                <a className="link-chip" href={recorded.aws_session.postmortem_url} target="_blank" rel="noreferrer">
                  Postmortem
                </a>
                <a className="link-chip" href={recorded.aws_session.finops_url} target="_blank" rel="noreferrer">
                  FinOps Report
                </a>
                <a className="link-chip" href={recorded.aws_session.evidence_repo_url} target="_blank" rel="noreferrer">
                  Raw Evidence
                </a>
              </div>
            </div>
          )}

          {recorded ? (
            <details className="details-disclosure">
              <summary className="details-summary">
                <span>Inspect Raw Evidence JSON ({recorded.run_id})</span>
                <svg
                  className="details-chevron"
                  width="16"
                  height="16"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="2"
                  aria-hidden="true"
                >
                  <polyline points="6 9 12 15 18 9" />
                </svg>
              </summary>
              <div className="details-body">
                <div className="code-box">
                  <div className="code-meta mono">
                    <span>Recorded Run: {recorded.run_id}</span>
                    <span>Environment: {recorded.environment}</span>
                  </div>
                  <pre>{JSON.stringify(recorded, null, 2)}</pre>
                </div>
              </div>
            </details>
          ) : (
            <div className="empty-state">Loading recorded local evidence...</div>
          )}
        </div>
      ) : (
        <div>
          <div className="field-group">
            <span className="field-label">Target Local Container</span>
            <div className="button-row" role="group" aria-label="Select local target container">
              <button
                type="button"
                className="mode-btn"
                aria-pressed={target === 'stable'}
                onClick={() => onTargetChange('stable')}
              >
                Stable ({LOCAL_API_URLS.stable.replace('http://', '')})
              </button>
              <button
                type="button"
                className="mode-btn"
                aria-pressed={target === 'candidate'}
                onClick={() => onTargetChange('candidate')}
              >
                Candidate ({LOCAL_API_URLS.candidate.replace('http://', '')})
              </button>
            </div>
          </div>

          <div className="checkout-controls">
            <div className="qty-row">
              <span className="field-label">Qty</span>
              <div className="stepper" role="group" aria-label="Checkout quantity">
                <button
                  type="button"
                  aria-label="Decrease quantity"
                  disabled={quantity <= 1 || busy}
                  onClick={() => onQuantityChange(Math.max(1, quantity - 1))}
                >
                  -
                </button>
                <span className="stepper-val mono">{quantity}</span>
                <button
                  type="button"
                  aria-label="Increase quantity"
                  disabled={quantity >= PRODUCT_CATALOG.maxQuantity || busy}
                  onClick={() => onQuantityChange(Math.min(PRODUCT_CATALOG.maxQuantity, quantity + 1))}
                >
                  +
                </button>
              </div>
              <span className="mono" style={{ fontWeight: 700 }}>
                {quantity * PRODUCT_CATALOG.unitPriceThb} THB
              </span>
            </div>

            <div className="button-row action-group" style={{ marginBottom: 0 }}>
              <button
                type="button"
                className="btn-primary"
                disabled={busy}
                onClick={onSendCheckout}
              >
                {busy ? 'Sending...' : 'Send Checkout (200)'}
              </button>
              <button
                type="button"
                disabled={busy}
                onClick={onSendInvalid}
              >
                Test Invalid Qty (400)
              </button>
            </div>
          </div>

          {errorMsg && <div className="error-banner">{errorMsg}</div>}

          {lastSample ? (
            <div className="code-box">
              <div className="code-meta mono">
                <span>
                  HTTP {lastSample.httpStatus} · {lastSample.release}
                </span>
                <span>{lastSample.durationMs} ms</span>
              </div>
              <pre>{JSON.stringify({ headers: lastSample.responseHeaders, body: lastSample.responseBody }, null, 2)}</pre>
            </div>
          ) : (
            <div className="empty-state">
              No checkout requests sent yet. Start local containers with <code className="mono">make local-up</code> and click <strong>Send Checkout (200)</strong>.
            </div>
          )}
        </div>
      )}
    </article>
  );
}
