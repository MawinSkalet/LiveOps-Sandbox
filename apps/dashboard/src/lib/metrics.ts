import type { CheckoutSample, MetricsSummary } from './types';

/**
 * Computes the nearest-rank 95th percentile latency in milliseconds.
 * Returns null when no samples exist so the UI displays an honest empty state.
 */
export function calculateP95(values: number[]): number | null {
  if (values.length === 0) {
    return null;
  }
  const sorted = [...values].sort((a, b) => a - b);
  const rank = Math.ceil(0.95 * sorted.length) - 1;
  const idx = Math.max(0, Math.min(sorted.length - 1, rank));
  return Number(sorted[idx].toFixed(2));
}

/**
 * Aggregates real checkout/probe request samples without fabricating defaults.
 */
export function summarizeSamples(samples: CheckoutSample[]): MetricsSummary {
  if (samples.length === 0) {
    return {
      totalRequests: 0,
      byRelease: {},
      successCount: 0,
      clientErrorCount: 0,
      serverErrorCount: 0,
      httpErrorCount: 0,
      errorRatePct: null,
      p95LatencyMs: null,
    };
  }

  const byRelease: Record<string, number> = {};
  const latencies: number[] = [];
  let successCount = 0;
  let clientErrorCount = 0;
  let serverErrorCount = 0;

  for (const s of samples) {
    const releaseKey = s.release || 'unknown';
    byRelease[releaseKey] = (byRelease[releaseKey] ?? 0) + 1;
    latencies.push(s.durationMs);

    if (s.httpStatus >= 200 && s.httpStatus < 300) {
      successCount += 1;
    } else if (s.httpStatus >= 400 && s.httpStatus < 500) {
      clientErrorCount += 1;
    } else if (s.httpStatus >= 500) {
      serverErrorCount += 1;
    }
  }

  const httpErrorCount = clientErrorCount + serverErrorCount;
  const errorRatePct = Number(((httpErrorCount / samples.length) * 100).toFixed(2));

  return {
    totalRequests: samples.length,
    byRelease,
    successCount,
    clientErrorCount,
    serverErrorCount,
    httpErrorCount,
    errorRatePct,
    p95LatencyMs: calculateP95(latencies),
  };
}
