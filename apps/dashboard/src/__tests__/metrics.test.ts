import { describe, expect, it } from 'vitest';
import { calculateP95, summarizeSamples } from '../lib/metrics';
import type { CheckoutSample } from '../lib/types';

function makeSample(overrides: Partial<CheckoutSample>): CheckoutSample {
  return {
    id: 'sample_1',
    timestampUtc: '2026-12-16T13:10:00Z',
    target: 'stable',
    endpoint: '/checkout',
    probeMode: 'public',
    httpStatus: 200,
    durationMs: 12.5,
    release: 'v1.0.0-stable',
    commit: '21dac15',
    executedVersion: 'v1.0.0-stable',
    runtime: 'local',
    requestId: 'req_1',
    errorCode: null,
    responseHeaders: {},
    responseBody: {},
    ...overrides,
  };
}

describe('calculateP95', () => {
  it('returns null when no values exist', () => {
    expect(calculateP95([])).toBeNull();
  });

  it('returns the single measurement for 1 sample', () => {
    expect(calculateP95([14.345])).toBe(14.35);
  });

  it('computes 95th percentile across 20 values', () => {
    const values = Array.from({ length: 20 }, (_, i) => i + 1);
    expect(calculateP95(values)).toBe(19);
  });
});

describe('summarizeSamples', () => {
  it('returns an honest empty state when samples are empty', () => {
    const summary = summarizeSamples([]);
    expect(summary.totalRequests).toBe(0);
    expect(summary.p95LatencyMs).toBeNull();
    expect(summary.errorRatePct).toBeNull();
    expect(summary.byRelease).toEqual({});
  });

  it('aggregates counts by release, HTTP errors, and p95 latency', () => {
    const samples = [
      makeSample({ id: '1', release: 'v1.0.0-stable', httpStatus: 200, durationMs: 10 }),
      makeSample({ id: '2', release: 'v1.0.0-stable', httpStatus: 400, durationMs: 20 }),
      makeSample({ id: '3', release: 'v1.1.0-candidate', httpStatus: 500, durationMs: 50 }),
    ];

    const summary = summarizeSamples(samples);
    expect(summary.totalRequests).toBe(3);
    expect(summary.byRelease).toEqual({
      'v1.0.0-stable': 2,
      'v1.1.0-candidate': 1,
    });
    expect(summary.successCount).toBe(1);
    expect(summary.clientErrorCount).toBe(1);
    expect(summary.serverErrorCount).toBe(1);
    expect(summary.httpErrorCount).toBe(2);
    expect(summary.errorRatePct).toBe(66.67);
    expect(summary.p95LatencyMs).toBe(50);
  });
});
