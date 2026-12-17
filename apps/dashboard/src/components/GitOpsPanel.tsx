import type { GitOpsStatusDocument } from '../lib/types';

interface GitOpsPanelProps {
  gitops: GitOpsStatusDocument | null;
}

export function GitOpsPanel({ gitops }: GitOpsPanelProps) {
  if (!gitops) {
    return (
      <section className="card" aria-label="Phase 2 Kubernetes and GitOps Arena">
        <div className="panel-head">
          <h2 className="panel-title">K8s Arena &amp; GitOps Drift (Phase 2)</h2>
          <span className="pill mono">Loading...</span>
        </div>
        <div className="empty-state">Loading GitOps arena status...</div>
      </section>
    );
  }

  const isSleeping = gitops.cluster_mode === 'sleeping';

  return (
    <section className="card" aria-label="Phase 2 Kubernetes and GitOps Arena">
      <div className="panel-head">
        <h2 className="panel-title">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
            <polygon points="12 2 2 7 12 12 22 7 12 2" />
            <polyline points="2 17 12 22 22 17" />
            <polyline points="2 12 12 17 22 12" />
          </svg>
          K8s Arena &amp; GitOps Drift (Phase 2)
        </h2>
        <span className={`pill mono ${isSleeping ? '' : 'pill-success'}`}>
          {isSleeping ? 'Cluster Sleeping · FinOps ($0.00/hr)' : gitops.cluster_mode}
        </span>
      </div>

      <div className="workspace-grid">
        <div className="sub-box" style={{ marginBottom: 0 }}>
          <div style={{ fontWeight: 700, marginBottom: '6px' }}>Desired State (Git)</div>
          <div className="mono" style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
            <div>Path: {gitops.desired.path}</div>
            <div>Commit: {gitops.desired.git_commit}</div>
            <div>Replicas: {gitops.desired.replicas}</div>
            <div style={{ wordBreak: 'break-all' }}>Digest: {gitops.desired.image_digest}</div>
          </div>
        </div>

        <div className="sub-box" style={{ marginBottom: 0 }}>
          <div style={{ fontWeight: 700, marginBottom: '6px' }}>Live Cluster State (Argo CD)</div>
          <div className="mono" style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
            <div>Sync: {gitops.live.sync_status}</div>
            <div>Health: {gitops.live.health_status}</div>
            <div>Replicas: {gitops.live.replicas}</div>
            <div>Drift Detected: {String(gitops.live.drift_detected)}</div>
          </div>
        </div>
      </div>

      <div style={{ marginTop: '10px', fontSize: '12px', color: 'var(--text-muted)' }}>
        {gitops.self_heal_events.length === 0 ? (
          gitops.note || 'No self-heal events recorded yet (scheduled for Phase 2A local kind rehearsal).'
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
            {gitops.last_sync_utc && gitops.last_sync_utc !== 'unavailable' && (
              <div className="mono">Last Verified Sync (UTC): {gitops.last_sync_utc}</div>
            )}
            {gitops.note && <div>{gitops.note}</div>}
            {gitops.self_heal_events.map((ev) => (
              <div key={`${ev.detected_utc}-${ev.resolved_utc}`} className="sub-box" style={{ marginBottom: 0 }}>
                <div className="mono" style={{ fontWeight: 700, color: 'var(--text)' }}>
                  {ev.detected_utc} -&gt; {ev.resolved_utc}
                </div>
                <div style={{ marginTop: '4px' }}>{ev.reason}</div>
              </div>
            ))}
          </div>
        )}
      </div>
    </section>
  );
}
