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

const BASE_URL = (__ENV.BASE_URL || '').replace(/\/+$/, '');

// Hard client-side caps matching the server-side control-api and Fargate guardrails.
const K6_RPS = parseBoundedInt(__ENV.K6_RPS, 15, 1, 20);
const K6_DURATION_SEC = parseBoundedInt(__ENV.K6_DURATION_SEC, 30, 10, 90);
const K6_MAX_VUS = parseBoundedInt(__ENV.K6_MAX_VUS, 10, 1, 10);
const PRE_ALLOCATED_VUS = Math.min(5, K6_MAX_VUS);

const reqsStable = new Counter('reqs_stable');
const reqsCandidate = new Counter('reqs_candidate');
const reqsOther = new Counter('reqs_other');
const status2xx = new Counter('status_2xx');
const status4xx = new Counter('status_4xx');
const status5xx = new Counter('status_5xx');

export const options = {
  summaryTrendStats: ['avg', 'min', 'med', 'p(50)', 'p(90)', 'p(95)', 'max'],
  scenarios: {
    canary: {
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
    http_req_failed: ['rate<0.05'],
    checks: ['rate>0.95'],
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
  timeout: '15s',
};

export function setup() {
  if (!BASE_URL) {
    throw new Error('BASE_URL environment variable is required (e.g. https://xxxx.execute-api.ap-southeast-2.amazonaws.com)');
  }
}

export default function () {
  // No retries: single bounded POST /checkout request per iteration.
  const res = http.post(`${BASE_URL}/checkout`, CHECKOUT_PAYLOAD, REQUEST_PARAMS);

  const release = getHeader(res.headers, 'X-Release-Version');
  const executedVersion = getHeader(res.headers, 'X-Executed-Version');

  if (release === 'v1.0.0-stable') {
    reqsStable.add(1);
  } else if (release === 'v1.1.0-candidate') {
    reqsCandidate.add(1);
  } else {
    reqsOther.add(1);
  }

  if (res.status >= 200 && res.status < 300) {
    status2xx.add(1);
  } else if (res.status >= 400 && res.status < 500) {
    status4xx.add(1);
  } else if (res.status >= 500) {
    status5xx.add(1);
  }

  check(res, {
    'checkout status 200': (r) => r.status === 200,
    'checkout approved 980 THB': (r) => {
      try {
        const body = r.json();
        return body && body.status === 'approved' && body.total_thb === 980;
      } catch (_) {
        return false;
      }
    },
    'has X-Release-Version header': () => release !== '',
    'has X-Executed-Version header': () => executedVersion !== '',
  });
}

export function handleSummary(data) {
  const durationVals =
    (data.metrics && data.metrics.http_req_duration && data.metrics.http_req_duration.values) || {};
  const p50Raw = durationVals['p(50)'] !== undefined ? durationVals['p(50)'] : durationVals.med;

  const summary = {
    total_requests: metricValue(data, 'http_reqs', 'count'),
    observed_counts: {
      stable: metricValue(data, 'reqs_stable', 'count'),
      candidate: metricValue(data, 'reqs_candidate', 'count'),
      other: metricValue(data, 'reqs_other', 'count'),
    },
    status_counts: {
      '2xx': metricValue(data, 'status_2xx', 'count'),
      '4xx': metricValue(data, 'status_4xx', 'count'),
      '5xx': metricValue(data, 'status_5xx', 'count'),
    },
    p50_ms: round2(Number(p50Raw || 0)),
    p95_ms: round2(Number(durationVals['p(95)'] || 0)),
    avg_ms: round2(Number(durationVals.avg || 0)),
    checks_passed: metricValue(data, 'checks', 'passes'),
    checks_failed: metricValue(data, 'checks', 'fails'),
    rps_configured: K6_RPS,
    duration_sec_configured: K6_DURATION_SEC,
    max_vus_configured: K6_MAX_VUS,
  };

  const lines = [
    '',
    '=== LiveOps Sandbox AWS Canary k6 Summary ===',
    `Target: ${BASE_URL}`,
    `Configured Cap: ${K6_RPS} RPS, ${K6_DURATION_SEC}s, maxVUs=${K6_MAX_VUS}, retries=0`,
    `Total Requests: ${summary.total_requests}`,
    `Observed Split: stable=${summary.observed_counts.stable}, candidate=${summary.observed_counts.candidate}, other=${summary.observed_counts.other}`,
    `Status Counts: 2xx=${summary.status_counts['2xx']}, 4xx=${summary.status_counts['4xx']}, 5xx=${summary.status_counts['5xx']}`,
    `Latency (ms): avg=${summary.avg_ms}, p50=${summary.p50_ms}, p95=${summary.p95_ms}`,
    `Checks: passed=${summary.checks_passed}, failed=${summary.checks_failed}`,
    '===LIVEOPS_K6_JSON_START===',
    JSON.stringify(summary, null, 2),
    '===LIVEOPS_K6_JSON_END===',
    '',
  ];

  return {
    stdout: lines.join('\n'),
  };
}
