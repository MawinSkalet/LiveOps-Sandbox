import type { MetricsSummary, RecordedEvidence, RuntimeMode } from '../lib/types';

interface MetricsStripProps {
  mode: RuntimeMode;
  summary: MetricsSummary;
  recorded: RecordedEvidence | null;
}

export function MetricsStrip({ mode, summary, recorded }: MetricsStripProps) {
  const releaseBreakdown =
    Object.entries(summary.byRelease)
      .map(([rel, count]) => `${rel}: ${count}`)
      .join(' | ') || 'No release samples yet';

  if (mode === 'offline') {
    const aws = recorded?.aws_session;
    if (aws) {
      return (
        <section id="overview" className="kpi-grid" aria-label="Offline Portfolio Metrics">
          <article className="card kpi-card kpi-card--info">
            <div className="kpi-label">
              <span>Runtime State</span>
              <span className="mono">AWS</span>
            </div>
            <div className="kpi-value mono">Offline</div>
            <div className="kpi-sub">
              {recorded?.aws_active_resources ?? 0} active AWS {aws.session_id} resources (verified teardown)
            </div>
          </article>

          <article className="card kpi-card kpi-card--success">
            <div className="kpi-label">
              <span>AWS Canary 90/10</span>
              <span className="mono">{aws.region}</span>
            </div>
            <div className="kpi-value kpi-value--success mono">
              {aws.observed_stable_requests} / {aws.observed_candidate_requests}
            </div>
            <div className="kpi-sub mono">
              Commit {recorded?.commit} · p95 {aws.k6_p95_ms} ms · {aws.k6_checks_passed}/{aws.k6_checks_total} checks
            </div>
          </article>

          <article className="card kpi-card kpi-card--success">
            <div className="kpi-label">
              <span>Measured Rollback</span>
              <span className="mono">Lambda Alias</span>
            </div>
            <div className="kpi-value kpi-value--success mono">
              {aws.recovery_seconds}s
            </div>
            <div className="kpi-sub mono">
              HTTP 500 on v{aws.candidate_version} -&gt; v{aws.stable_version} ({aws.follow_up_stable_probes_200} probes 200)
            </div>
          </article>

          <article className="card kpi-card kpi-card--success">
            <div className="kpi-label">
              <span>Active Cloud Cost</span>
              <span className="mono">FinOps</span>
            </div>
            <div className="kpi-value kpi-value--success mono">
              THB {recorded?.cash_charged_thb ?? 0}
            </div>
            <div className="kpi-sub mono">
              {recorded?.aws_active_resources ?? 0} active AWS resources · ${aws.remaining_credits_usd} USD credits
            </div>
          </article>
        </section>
      );
    }

    const checksText = recorded
      ? `${recorded.smoke_summary.stable_checks_passed + recorded.smoke_summary.candidate_checks_passed}/${recorded.smoke_summary.stable_checks_total + recorded.smoke_summary.candidate_checks_total} k6 checks`
      : 'Loading recorded snapshot';

    return (
      <section id="overview" className="kpi-grid" aria-label="Offline Portfolio Metrics">
        <article className="card kpi-card kpi-card--neutral">
          <div className="kpi-label">
            <span>Runtime State</span>
            <span className="mono">AWS</span>
          </div>
          <div className="kpi-value mono">Offline</div>
          <div className="kpi-sub">Zero requests sent to AWS or local containers</div>
        </article>

        <article className="card kpi-card kpi-card--success">
          <div className="kpi-label">
            <span>Latest Verified Run</span>
            <span className="mono">Local</span>
          </div>
          <div className="kpi-value kpi-value--success mono">
            {checksText}
          </div>
          <div className="kpi-sub mono">
            {recorded ? `Commit ${recorded.commit} @ ${recorded.captured_utc}` : 'Pending load'}
          </div>
        </article>

        <article className="card kpi-card kpi-card--info">
          <div className="kpi-label">
            <span>Cloud Session</span>
            <span className="mono">Phase 1D</span>
          </div>
          <div className="kpi-value mono">Not Run</div>
          <div className="kpi-sub">Scheduled after Phase 1C Terraform setup</div>
        </article>

        <article className="card kpi-card kpi-card--success">
          <div className="kpi-label">
            <span>Active Cloud Cost</span>
            <span className="mono">FinOps</span>
          </div>
          <div className="kpi-value kpi-value--success mono">
            THB 0
          </div>
          <div className="kpi-sub mono">
            {recorded ? `${recorded.aws_active_resources} active AWS resources` : '0 active AWS resources'}
          </div>
        </article>
      </section>
    );
  }

  return (
    <section id="overview" className="kpi-grid" aria-label="Live Local Session Metrics">
      <article className="card kpi-card kpi-card--info">
        <div className="kpi-label">
          <span>Requests Sampled</span>
          <span className="mono">Local</span>
        </div>
        <div className="kpi-value mono">
          {summary.totalRequests === 0 ? '0' : summary.totalRequests}
        </div>
        <div className="kpi-sub mono">{releaseBreakdown}</div>
      </article>

      <article className="card kpi-card kpi-card--success">
        <div className="kpi-label">
          <span>Successful (2xx)</span>
          <span className="mono">HTTP</span>
        </div>
        <div className="kpi-value kpi-value--success mono">
          {summary.totalRequests === 0 ? '—' : summary.successCount}
        </div>
        <div className="kpi-sub">
          {summary.totalRequests === 0 ? 'Awaiting first local request' : 'Healthy 200 OK responses'}
        </div>
      </article>

      <article className="card kpi-card kpi-card--neutral">
        <div className="kpi-label">
          <span>HTTP Errors</span>
          <span className="mono">4xx / 5xx</span>
        </div>
        <div
          className={`kpi-value mono ${
            summary.serverErrorCount > 0
              ? 'kpi-value--danger'
              : summary.httpErrorCount > 0
                ? 'kpi-value--warning'
                : ''
          }`}
        >
          {summary.totalRequests === 0 ? '—' : `${summary.httpErrorCount} (${summary.errorRatePct}%)`}
        </div>
        <div className="kpi-sub mono">
          {summary.totalRequests === 0
            ? 'No error samples yet'
            : `4xx: ${summary.clientErrorCount} | 5xx: ${summary.serverErrorCount}`}
        </div>
      </article>

      <article className="card kpi-card kpi-card--info">
        <div className="kpi-label">
          <span>p95 Latency</span>
          <span className="mono">Client</span>
        </div>
        <div className="kpi-value mono">
          {summary.p95LatencyMs === null ? '—' : `${summary.p95LatencyMs} ms`}
        </div>
        <div className="kpi-sub">
          {summary.p95LatencyMs === null ? 'Send requests to measure p95' : 'Measured across local samples'}
        </div>
      </article>
    </section>
  );
}
