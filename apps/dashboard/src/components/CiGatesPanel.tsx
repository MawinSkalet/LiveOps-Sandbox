import { useState } from 'react';
import type { CiStatusDocument, GateStatus } from '../lib/types';

interface CiGatesPanelProps {
  ciStatus: CiStatusDocument | null;
}

function gatePillClass(status: GateStatus): string {
  if (status === 'pass') return 'pill-success';
  if (status === 'fail') return 'pill-danger';
  return 'pill-warning';
}

export function CiGatesPanel({ ciStatus }: CiGatesPanelProps) {
  const [viewKind, setViewKind] = useState<'current' | 'blocked_example'>('current');

  if (!ciStatus) {
    return (
      <section id="ci-gates" className="card" aria-label="Read-Only CI/CD and DevSecOps Gates">
        <div className="panel-head">
          <h2 className="panel-title">CI/CD &amp; DevSecOps Gates (Read-Only)</h2>
          <span className="pill mono">Loading...</span>
        </div>
        <div className="empty-state">Loading sanitized CI gate snapshot...</div>
      </section>
    );
  }

  const record = viewKind === 'current' ? ciStatus.current : ciStatus.reference_blocked_example;

  return (
    <section id="ci-gates" className="card" aria-label="Read-Only CI/CD and DevSecOps Gates">
      <div className="panel-head">
        <h2 className="panel-title">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
            <path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z" />
          </svg>
          CI/CD &amp; DevSecOps Gates (Read-Only)
        </h2>

        <div className="mode-switch" role="group" aria-label="CI status snapshot selector">
          <button
            type="button"
            className="mode-btn"
            aria-pressed={viewKind === 'current'}
            onClick={() => setViewKind('current')}
          >
            Current Snapshot
          </button>
          <button
            type="button"
            className="mode-btn"
            aria-pressed={viewKind === 'blocked_example'}
            onClick={() => setViewKind('blocked_example')}
          >
            Blocked-Release Example
          </button>
        </div>
      </div>

      {viewKind === 'blocked_example' && (
        <div className="notice-banner">
          <strong>Illustrative Reference Example:</strong> Demonstrates how a failing gate (Gitleaks) sets{' '}
          <code className="mono">release_blocked: true</code> and skips image build/push so{' '}
          <code className="mono">v1.0.0-stable</code> remains untouched.
        </div>
      )}

      {record.release_blocked ? (
        <div className="error-banner mono">
          RELEASE BLOCKED ({record.conclusion.toUpperCase()}) · Branch {record.branch} · Commit {record.commit}
        </div>
      ) : (
        <div className="sub-box">
          <div className="kv-inline mono">
            <span>Source: {ciStatus.status_source}</span>
            <span>Commit: {record.commit}</span>
            <span>Updated: {record.updated_utc}</span>
            <a className="link-inline" href={record.workflow_url} target="_blank" rel="noreferrer">
              GitHub Actions
            </a>
          </div>
        </div>
      )}

      <div className="gate-grid">
        {record.gates.map((gate) => (
          <div key={gate.name} className="gate-item">
            <span className="gate-name">{gate.name}</span>
            <span className={`pill mono ${gatePillClass(gate.status)}`}>{gate.status.toUpperCase()}</span>
          </div>
        ))}
      </div>

      <div className="panel-footnote">
        Security boundary: this panel is strictly one-way read-only (consumes sanitized <code className="mono">ci-status.json</code>) and has zero workflow-trigger or AWS deployment permissions.
      </div>
    </section>
  );
}
