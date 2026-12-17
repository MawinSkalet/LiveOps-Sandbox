import type { CheckoutSample, RecordedEvidence, RuntimeMode } from '../lib/types';

interface TelemetryPanelProps {
  mode: RuntimeMode;
  samples: CheckoutSample[];
  recorded?: RecordedEvidence | null;
}

export function TelemetryPanel({ mode, samples, recorded }: TelemetryPanelProps) {
  if (mode === 'offline' && samples.length === 0) {
    const aws = recorded?.aws_session;
    if (aws) {
      const total = Math.max(1, aws.k6_total_requests);
      const stablePct = ((aws.observed_stable_requests / total) * 100).toFixed(1);
      const candidatePct = ((aws.observed_candidate_requests / total) * 100).toFixed(1);

      return (
        <section id="telemetry" className="card" aria-label="Recorded AWS Canary Split and Rollback Timeline">
          <div className="panel-head">
            <h2 className="panel-title">
              <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
                <line x1="18" y1="20" x2="18" y2="10" />
                <line x1="12" y1="20" x2="12" y2="4" />
                <line x1="6" y1="20" x2="6" y2="14" />
              </svg>
              Recorded AWS Canary Split &amp; Rollback Timeline (Offline Snapshot)
            </h2>
            <span className="pill pill-info mono">Offline · Recorded AWS Run</span>
          </div>

          <div className="info-banner">
            <strong>Historical AWS Session ({recorded?.run_id}):</strong> Bounded k6 run sent{' '}
            <code className="mono">{aws.k6_total_requests}</code> requests across 90/10 Lambda alias weights (
            <code className="mono">p50={aws.k6_p50_ms} ms</code>, <code className="mono">p95={aws.k6_p95_ms} ms</code>,{' '}
            <code className="mono">{aws.k6_checks_passed}/{aws.k6_checks_total}</code> checks passed).
          </div>

          <div
            className="canary-visual"
            role="img"
            aria-label={`Observed canary split: stable ${aws.observed_stable_requests} requests (${stablePct}%), candidate ${aws.observed_candidate_requests} requests (${candidatePct}%)`}
          >
            <div className="canary-bar">
              <div
                className="canary-seg-stable"
                style={{ width: `${stablePct}%` }}
              />
              <div
                className="canary-seg-candidate"
                style={{ width: `${candidatePct}%` }}
              />
            </div>

            <div className="canary-legend mono">
              <span className="legend-item">
                <span className="legend-dot" style={{ background: 'var(--success)' }} aria-hidden="true" />
                v{aws.stable_version} Stable: {aws.observed_stable_requests} req ({stablePct}%)
              </span>
              <span className="legend-item">
                <span className="legend-dot" style={{ background: 'var(--warning)' }} aria-hidden="true" />
                v{aws.candidate_version} Candidate: {aws.observed_candidate_requests} req ({candidatePct}%)
              </span>
            </div>
          </div>

          <div className="table-wrap">
            <table className="responsive-table">
              <thead>
                <tr>
                  <th>UTC Timestamp</th>
                  <th>Phase / Event</th>
                  <th>Target</th>
                  <th>Observed Result</th>
                </tr>
              </thead>
              <tbody>
                <tr>
                  <td data-label="UTC Timestamp" className="mono">{aws.first_500_utc}</td>
                  <td data-label="Phase / Event">Controlled Candidate Defect Probe</td>
                  <td data-label="Target" className="mono">v{aws.candidate_version} (v1.1.0-candidate)</td>
                  <td data-label="Observed Result" className="mono">
                    <span className="pill pill-danger">HTTP 500</span>
                  </td>
                </tr>
                <tr>
                  <td data-label="UTC Timestamp" className="mono">{aws.rollback_updated_utc}</td>
                  <td data-label="Phase / Event">Lambda Alias Rollback Executed</td>
                  <td data-label="Target" className="mono">live -&gt; 100% v{aws.stable_version}</td>
                  <td data-label="Observed Result" className="mono">
                    <span className="pill pill-info">Alias Updated</span>
                  </td>
                </tr>
                <tr>
                  <td data-label="UTC Timestamp" className="mono">{aws.first_recovered_200_utc}</td>
                  <td data-label="Phase / Event">First Post-Rollback Stable Probe</td>
                  <td data-label="Target" className="mono">v{aws.stable_version} (v1.0.0-stable)</td>
                  <td data-label="Observed Result" className="mono">
                    <span className="pill pill-success">HTTP 200 · {aws.recovery_seconds}s ({aws.follow_up_stable_probes_200} follow-up)</span>
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </section>
      );
    }

    return (
      <section id="telemetry" className="card" aria-label="Request Telemetry">
        <div className="panel-head">
          <h2 className="panel-title">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
              <line x1="18" y1="20" x2="18" y2="10" />
              <line x1="12" y1="20" x2="12" y2="4" />
              <line x1="6" y1="20" x2="6" y2="14" />
            </svg>
            Request Telemetry &amp; Log
          </h2>
          <span className="pill mono">Offline</span>
        </div>
        <div className="empty-state">
          No live telemetry active while in <strong>Offline / Recorded</strong> mode. Switch to <strong>Local Live</strong> to send real requests to local containers and inspect latency/status samples.
        </div>
      </section>
    );
  }

  if (samples.length === 0) {
    return (
      <section id="telemetry" className="card" aria-label="Request Telemetry">
        <div className="panel-head">
          <h2 className="panel-title">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
              <line x1="18" y1="20" x2="18" y2="10" />
              <line x1="12" y1="20" x2="12" y2="4" />
              <line x1="6" y1="20" x2="6" y2="14" />
            </svg>
            Request Telemetry &amp; Log
          </h2>
          <span className="pill mono">0 Samples</span>
        </div>
        <div className="empty-state">
          Empty state: no samples recorded yet. Trigger a checkout or operator probe above to populate real latency and HTTP status measurements.
        </div>
      </section>
    );
  }

  const recent = samples.slice(-16);
  const maxLatency = Math.max(10, ...recent.map((s) => s.durationMs));
  const svgW = 640;
  const svgH = 168;
  const leftPad = 48;
  const bottomPad = 26;
  const topPad = 14;
  const plotW = svgW - leftPad - 12;
  const plotH = svgH - topPad - bottomPad;
  const step = plotW / Math.max(1, recent.length);
  const barW = Math.min(28, Math.max(12, step * 0.65));

  return (
    <section id="telemetry" className="card" aria-label="Request Telemetry">
      <div className="panel-head">
        <h2 className="panel-title">
          <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
            <line x1="18" y1="20" x2="18" y2="10" />
            <line x1="12" y1="20" x2="12" y2="4" />
            <line x1="6" y1="20" x2="6" y2="14" />
          </svg>
          Live Request Telemetry (Last {recent.length} Samples)
        </h2>
        <span className="pill pill-info mono">Total: {samples.length}</span>
      </div>

      <div className="canary-legend mono" style={{ marginTop: 0, marginBottom: '10px', justifyContent: 'flex-start' }}>
        <span className="legend-item">
          <span className="legend-dot" style={{ background: 'var(--success)' }} aria-hidden="true" />
          2xx Healthy
        </span>
        <span className="legend-item">
          <span className="legend-dot" style={{ background: 'var(--warning)' }} aria-hidden="true" />
          4xx Client
        </span>
        <span className="legend-item">
          <span className="legend-dot" style={{ background: 'var(--danger)' }} aria-hidden="true" />
          5xx Server
        </span>
      </div>

      <div className="chart-scroll">
        <svg
          viewBox={`0 0 ${svgW} ${svgH}`}
          style={{ width: '100%', minWidth: '340px', height: '168px', display: 'block' }}
          role="img"
          aria-label="Latency and HTTP status per request sample"
        >
          {[0, Math.round(maxLatency / 2), Math.ceil(maxLatency)].map((tick) => {
            const y = topPad + plotH - (tick / maxLatency) * plotH;
            return (
              <g key={tick}>
                <line x1={leftPad} y1={y} x2={svgW - 12} y2={y} stroke="var(--border)" strokeDasharray="3 3" strokeWidth="1" />
                <text x={leftPad - 6} y={y + 4} textAnchor="end" fill="var(--text-muted)" fontSize="11" fontFamily="var(--font-mono)">
                  {tick}ms
                </text>
              </g>
            );
          })}

          {recent.map((s, idx) => {
            const barH = Math.max(4, (s.durationMs / maxLatency) * plotH);
            const x = leftPad + idx * step + (step - barW) / 2;
            const y = topPad + plotH - barH;
            const fill = s.httpStatus >= 500 ? 'var(--danger)' : s.httpStatus >= 400 ? 'var(--warning)' : 'var(--success)';
            return (
              <g key={s.id}>
                <rect x={x} y={y} width={barW} height={barH} rx="3" fill={fill}>
                  <title>{`${s.release} | HTTP ${s.httpStatus} | ${s.durationMs} ms`}</title>
                </rect>
                <text x={x + barW / 2} y={svgH - 6} textAnchor="middle" fill="var(--text-secondary)" fontSize="11" fontFamily="var(--font-mono)">
                  {s.httpStatus}
                </text>
              </g>
            );
          })}
        </svg>
      </div>

      <div className="table-wrap">
        <table className="responsive-table">
          <thead>
            <tr>
              <th>UTC</th>
              <th>Probe Mode</th>
              <th>Endpoint</th>
              <th>Release</th>
              <th>Status</th>
              <th>Duration</th>
              <th>Request ID</th>
            </tr>
          </thead>
          <tbody>
            {[...samples].reverse().slice(0, 12).map((s) => (
              <tr key={s.id}>
                <td data-label="UTC" className="mono">{s.timestampUtc}</td>
                <td data-label="Probe Mode" className="mono">{s.probeMode}</td>
                <td data-label="Endpoint" className="mono">{s.endpoint}</td>
                <td data-label="Release" className="mono">{s.release}</td>
                <td data-label="Status" className="mono">
                  <span
                    className={`pill ${
                      s.httpStatus >= 500 ? 'pill-danger' : s.httpStatus >= 400 ? 'pill-warning' : 'pill-success'
                    }`}
                  >
                    {s.httpStatus}
                  </span>
                </td>
                <td data-label="Duration" className="mono">{s.durationMs} ms</td>
                <td data-label="Request ID" className="mono break-anywhere">{s.requestId}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}
