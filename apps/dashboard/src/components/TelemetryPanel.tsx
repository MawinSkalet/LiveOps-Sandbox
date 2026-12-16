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
      const barTotalW = 580;
      const stableW = Math.round((aws.observed_stable_requests / total) * barTotalW);
      const candidateW = Math.max(8, barTotalW - stableW);

      return (
        <section className="card" aria-label="Recorded AWS Canary Split and Rollback Timeline">
          <div className="panel-head">
            <h2 className="panel-title">
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
                <line x1="18" y1="20" x2="18" y2="10" />
                <line x1="12" y1="20" x2="12" y2="4" />
                <line x1="6" y1="20" x2="6" y2="14" />
              </svg>
              Recorded AWS Canary Split &amp; Rollback Timeline (Offline Snapshot)
            </h2>
            <span className="pill pill-info mono">Offline · Recorded AWS Run</span>
          </div>

          <div className="notice-banner">
            <strong>Historical AWS Session ({recorded?.run_id}):</strong> Bounded k6 run sent{' '}
            <code className="mono">{aws.k6_total_requests}</code> requests across 90/10 Lambda alias weights (
            <code className="mono">p50={aws.k6_p50_ms} ms</code>, <code className="mono">p95={aws.k6_p95_ms} ms</code>,{' '}
            <code className="mono">{aws.k6_checks_passed}/{aws.k6_checks_total}</code> checks passed).
          </div>

          <svg
            viewBox="0 0 600 54"
            style={{ width: '100%', height: '54px', display: 'block', marginBottom: '12px' }}
            role="img"
            aria-label={`Observed canary split: stable ${aws.observed_stable_requests} requests (${stablePct}%), candidate ${aws.observed_candidate_requests} requests (${candidatePct}%)`}
          >
            <rect x="10" y="8" width={stableW} height="22" rx="4" fill="var(--success)" />
            <rect x={10 + stableW + 2} y="8" width={Math.max(4, candidateW - 2)} height="22" rx="4" fill="var(--warning)" />
            <text x="10" y="46" fill="var(--text)" fontSize="11" fontFamily="var(--font-mono)">
              v{aws.stable_version} Stable: {aws.observed_stable_requests} req ({stablePct}%)
            </text>
            <text x="590" y="46" textAnchor="end" fill="var(--text)" fontSize="11" fontFamily="var(--font-mono)">
              v{aws.candidate_version} Candidate: {aws.observed_candidate_requests} req ({candidatePct}%)
            </text>
          </svg>

          <div className="table-wrap">
            <table>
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
                  <td className="mono">{aws.first_500_utc}</td>
                  <td>Controlled Candidate Defect Probe</td>
                  <td className="mono">v{aws.candidate_version} (v1.1.0-candidate)</td>
                  <td className="mono">
                    <span className="pill pill-danger">HTTP 500</span>
                  </td>
                </tr>
                <tr>
                  <td className="mono">{aws.rollback_updated_utc}</td>
                  <td>Lambda Alias Rollback Executed</td>
                  <td className="mono">live -&gt; 100% v{aws.stable_version}</td>
                  <td className="mono">
                    <span className="pill pill-info">Alias Updated</span>
                  </td>
                </tr>
                <tr>
                  <td className="mono">{aws.first_recovered_200_utc}</td>
                  <td>First Post-Rollback Stable Probe</td>
                  <td className="mono">v{aws.stable_version} (v1.0.0-stable)</td>
                  <td className="mono">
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
      <section className="card" aria-label="Request Telemetry">
        <div className="panel-head">
          <h2 className="panel-title">
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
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
      <section className="card" aria-label="Request Telemetry">
        <div className="panel-head">
          <h2 className="panel-title">
            <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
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
  const svgH = 160;
  const leftPad = 42;
  const bottomPad = 24;
  const topPad = 14;
  const plotW = svgW - leftPad - 12;
  const plotH = svgH - topPad - bottomPad;
  const step = plotW / Math.max(1, recent.length);
  const barW = Math.min(28, Math.max(10, step * 0.65));

  return (
    <section className="card" aria-label="Request Telemetry">
      <div className="panel-head">
        <h2 className="panel-title">
          <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
            <line x1="18" y1="20" x2="18" y2="10" />
            <line x1="12" y1="20" x2="12" y2="4" />
            <line x1="6" y1="20" x2="6" y2="14" />
          </svg>
          Live Request Telemetry (Last {recent.length} Samples)
        </h2>
        <span className="pill pill-info mono">Total: {samples.length}</span>
      </div>

      <svg
        viewBox={`0 0 ${svgW} ${svgH}`}
        style={{ width: '100%', height: '160px', display: 'block', marginBottom: '12px' }}
        role="img"
        aria-label="Latency and HTTP status per request sample"
      >
        {[0, Math.round(maxLatency / 2), Math.ceil(maxLatency)].map((tick) => {
          const y = topPad + plotH - (tick / maxLatency) * plotH;
          return (
            <g key={tick}>
              <line x1={leftPad} y1={y} x2={svgW - 12} y2={y} stroke="var(--border)" strokeDasharray="3 3" strokeWidth="1" />
              <text x={leftPad - 6} y={y + 3} textAnchor="end" fill="var(--text-muted)" fontSize="10" fontFamily="var(--font-mono)">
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
              <text x={x + barW / 2} y={svgH - 6} textAnchor="middle" fill="var(--text-muted)" fontSize="10" fontFamily="var(--font-mono)">
                {s.httpStatus}
              </text>
            </g>
          );
        })}
      </svg>

      <div className="table-wrap">
        <table>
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
                <td className="mono">{s.timestampUtc}</td>
                <td className="mono">{s.probeMode}</td>
                <td className="mono">{s.endpoint}</td>
                <td className="mono">{s.release}</td>
                <td className="mono">
                  <span
                    className={`pill ${
                      s.httpStatus >= 500 ? 'pill-danger' : s.httpStatus >= 400 ? 'pill-warning' : 'pill-success'
                    }`}
                  >
                    {s.httpStatus}
                  </span>
                </td>
                <td className="mono">{s.durationMs} ms</td>
                <td className="mono">{s.requestId}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </section>
  );
}
