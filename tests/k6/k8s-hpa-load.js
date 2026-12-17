import http from 'k6/http';
import { check } from 'k6';
import { Counter } from 'k6/metrics';

function parseBoundedInt(rawValue, defaultValue, minValue, maxValue) {
  if (rawValue === undefined || rawValue === null || String(rawValue).trim() === '') {
    return defaultValue;
  }
  const parsed = Number.parseInt(String(rawValue).trim(), 10);
  if (!Number.isFinite(parsed)) {
    return defaultValue;
  }
  return Math.max(minValue, Math.min(maxValue, parsed));
}

const BASE_URL = (__ENV.BASE_URL || 'http://127.0.0.1:18080').replace(/\/+$/, '');

// Bounded local kind load generator ceilings (target: sustain CPU >50% of 25m request per pod).
const K6_RPS = parseBoundedInt(__ENV.K6_RPS, 150, 10, 250);
const K6_DURATION_SEC = parseBoundedInt(__ENV.K6_DURATION_SEC, 45, 10, 60);
const K6_MAX_VUS = parseBoundedInt(__ENV.K6_MAX_VUS, 25, 1, 30);
const PRE_ALLOCATED_VUS = Math.min(10, K6_MAX_VUS);

const status2xx = new Counter('status_2xx');
const statusNon2xx = new Counter('status_non_2xx');

export const options = {
  summaryTrendStats: ['avg', 'min', 'med', 'p(50)', 'p(90)', 'p(95)', 'max'],
  scenarios: {
    hpa_load: {
      executor: 'constant-arrival-rate',
      rate: K6_RPS,
      timeUnit: '1s',
      duration: `${K6_DURATION_SEC}s`,
      preAllocatedVUs: PRE_ALLOCATED_VUS,
      maxVUs: K6_MAX_VUS,
      gracefulStop: '10s',
    },
  },
  thresholds: {
    http_req_failed: ['rate<0.02'],
    checks: ['rate>0.98'],
  },
};

function getHeader(headers, targetName) {
  const lower = targetName.toLowerCase();
  for (const key of Object.keys(headers)) {
    if (key.toLowerCase() === lower) {
      return String(headers[key]);
    }
  }
  return '';
}

function metricValue(data, metricName, fieldName = 'count') {
  const metric = data.metrics && data.metrics[metricName];
  if (!metric || !metric.values || metric.values[fieldName] === undefined) {
    return 0;
  }
  return metric.values[fieldName];
}

function round2(num) {
  if (!Number.isFinite(num)) {
    return 0;
  }
  return Math.round(num * 100) / 100;
}

const CHECKOUT_PAYLOAD = JSON.stringify({
  sku: 'LIVEOPS-PASS-01',
  quantity: 2,
});

const REQUEST_PARAMS = {
  headers: {
    'Content-Type': 'application/json',
  },
  timeout: '10s',
};

export function setup() {
  if (!BASE_URL) {
    throw new Error('BASE_URL must not be empty');
  }
}

export default function () {
  // No retries: single bounded POST /checkout request per iteration.
  const res = http.post(`${BASE_URL}/checkout`, CHECKOUT_PAYLOAD, REQUEST_PARAMS);
  const runtimeEnv = getHeader(res.headers, 'X-Runtime-Env');

  if (res.status >= 200 && res.status < 300) {
    status2xx.add(1);
  } else {
    statusNon2xx.add(1);
  }

  check(res, {
    'checkout status 200': (r) => r.status === 200,
    'has X-Runtime-Env header': () => runtimeEnv !== '',
  });
}

export function handleSummary(data) {
  const durationVals =
    (data.metrics && data.metrics.http_req_duration && data.metrics.http_req_duration.values) || {};
  const p50Raw = durationVals['p(50)'] !== undefined ? durationVals['p(50)'] : durationVals.med;

  const summary = {
    target: BASE_URL,
    rps_configured: K6_RPS,
    duration_sec_configured: K6_DURATION_SEC,
    max_vus_configured: K6_MAX_VUS,
    retries: 0,
    total_requests: metricValue(data, 'http_reqs', 'count'),
    status_2xx: metricValue(data, 'status_2xx', 'count'),
    status_non_2xx: metricValue(data, 'status_non_2xx', 'count'),
    avg_ms: round2(Number(durationVals.avg || 0)),
    p50_ms: round2(Number(p50Raw || 0)),
    p95_ms: round2(Number(durationVals['p(95)'] || 0)),
    checks_passed: metricValue(data, 'checks', 'passes'),
    checks_failed: metricValue(data, 'checks', 'fails'),
  };

  const lines = [
    '',
    '=== LiveOps Sandbox Local kind HPA Load Summary ===',
    `Target: ${BASE_URL}`,
    `Configured Cap: ${K6_RPS} RPS, ${K6_DURATION_SEC}s, maxVUs=${K6_MAX_VUS}, retries=0`,
    `Total Requests: ${summary.total_requests} (2xx=${summary.status_2xx}, non-2xx=${summary.status_non_2xx})`,
    `Latency (ms): avg=${summary.avg_ms}, p50=${summary.p50_ms}, p95=${summary.p95_ms}`,
    `Checks: passed=${summary.checks_passed}, failed=${summary.checks_failed}`,
    '===LIVEOPS_K6_K8S_JSON_START===',
    JSON.stringify(summary, null, 2),
    '===LIVEOPS_K6_K8S_JSON_END===',
    '',
  ];

  return {
    stdout: lines.join('\n'),
  };
}
