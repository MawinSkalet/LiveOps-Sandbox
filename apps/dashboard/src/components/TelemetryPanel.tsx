import type { CheckoutSample, RuntimeMode } from '../lib/types';

interface TelemetryPanelProps {
  mode: RuntimeMode;
  samples: CheckoutSample[];
}

export function TelemetryPanel({ mode, samples }: TelemetryPanelProps) {
  if (mode === 'offline' && samples.length === 0) {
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
