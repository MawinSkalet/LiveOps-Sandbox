import http from 'k6/http';
import { check } from 'k6';

const BASE_URL = __ENV.BASE_URL || 'http://host.docker.internal:8081';
const OPERATOR_TOKEN = __ENV.OPERATOR_TEST_TOKEN || 'local-dev-operator-token';

export const options = {
  vus: 1,
  iterations: 1,
  thresholds: {
    checks: ['rate==1.0'],
  },
};

function getHeader(headers, targetName) {
  const lower = targetName.toLowerCase();
  for (const key of Object.keys(headers)) {
    if (key.toLowerCase() === lower) {
      return headers[key];
    }
  }
  return '';
}

function hasAllStandardHeaders(res) {
  return (
    getHeader(res.headers, 'X-Request-Id') !== '' &&
    getHeader(res.headers, 'X-Release-Version') !== '' &&
    getHeader(res.headers, 'X-Git-Commit') !== '' &&
    getHeader(res.headers, 'X-Runtime-Env') !== '' &&
    getHeader(res.headers, 'X-Executed-Version') !== ''
  );
}

export default function () {
  // 1. GET /healthz
  const healthRes = http.get(`${BASE_URL}/healthz`);
  check(healthRes, {
    'healthz status 200': (r) => r.status === 200,
    'healthz body ok': (r) => r.json('status') === 'ok',
  });

  // 2. GET /readyz
  const readyRes = http.get(`${BASE_URL}/readyz`);
  check(readyRes, {
    'readyz status 200': (r) => r.status === 200,
    'readyz body ready': (r) => r.json('status') === 'ready',
  });

  // 3. GET /version + standard headers
  const versionRes = http.get(`${BASE_URL}/version`);
  const versionBody = versionRes.json();
  const release = versionBody.release;
  const failureCapable = versionBody.failure_capable === true;

  check(versionRes, {
    'version status 200': (r) => r.status === 200,
    'version has release & commit': () => typeof release === 'string' && release.length > 0 && typeof versionBody.commit === 'string',
    'version has standard X-* headers': (r) => hasAllStandardHeaders(r),
  });

  // 4. GET /product
  const productRes = http.get(`${BASE_URL}/product`);
  check(productRes, {
    'product status 200': (r) => r.status === 200,
    'product sku LIVEOPS-PASS-01': (r) => r.json('sku') === 'LIVEOPS-PASS-01',
    'product unit_price_thb 490': (r) => r.json('unit_price_thb') === 490,
  });

  // 5. POST /checkout valid public request
  const validPayload = JSON.stringify({ sku: 'LIVEOPS-PASS-01', quantity: 2 });
  const publicRes = http.post(`${BASE_URL}/checkout`, validPayload, {
    headers: { 'Content-Type': 'application/json' },
  });
  check(publicRes, {
    'public checkout status 200': (r) => r.status === 200,
    'public checkout approved 980 THB': (r) => r.json('status') === 'approved' && r.json('total_thb') === 980,
    'public checkout header matches release': (r) => getHeader(r.headers, 'X-Release-Version') === release,
  });

  // 6. POST /checkout invalid request
  const invalidRes = http.post(`${BASE_URL}/checkout`, JSON.stringify({ sku: 'LIVEOPS-PASS-01', quantity: 99 }), {
    headers: { 'Content-Type': 'application/json' },
  });
  check(invalidRes, {
    'invalid checkout status 400': (r) => r.status === 400,
    'invalid checkout error_code INVALID_CHECKOUT_INPUT': (r) => r.json('error_code') === 'INVALID_CHECKOUT_INPUT',
  });

  // 7. POST /checkout spoofed public request (fault header without operator token -> must stay 200)
  const spoofedRes = http.post(`${BASE_URL}/checkout`, validPayload, {
    headers: {
      'Content-Type': 'application/json',
      'X-LiveOps-Fault-Mode': 'checkout-500',
    },
  });
  check(spoofedRes, {
    'spoofed public checkout stays 200': (r) => r.status === 200 && r.json('status') === 'approved',
  });

  // 8. POST /test/checkout authenticated operator fault probe
  const opRes = http.post(`${BASE_URL}/test/checkout`, validPayload, {
    headers: {
      'Content-Type': 'application/json',
      'X-LiveOps-Fault-Mode': 'checkout-500',
      'X-LiveOps-Test-Token': OPERATOR_TOKEN,
    },
  });
  if (failureCapable) {
    check(opRes, {
      'candidate operator fault probe returns 500': (r) => r.status === 500,
      'candidate operator fault error_code CHECKOUT_CANDIDATE_FAULT': (r) => r.json('error_code') === 'CHECKOUT_CANDIDATE_FAULT',
      'candidate operator fault header matches release': (r) => getHeader(r.headers, 'X-Release-Version') === release,
    });
  } else {
    check(opRes, {
      'stable operator fault probe stays 200': (r) => r.status === 200,
      'stable operator fault status approved': (r) => r.json('status') === 'approved',
      'stable operator fault header matches release': (r) => getHeader(r.headers, 'X-Release-Version') === release,
    });
  }
}

export function handleSummary(data) {
  const passed = data.metrics.checks ? data.metrics.checks.values.passes : 0;
  const failed = data.metrics.checks ? data.metrics.checks.values.fails : 0;
  const reqs = data.metrics.http_reqs ? data.metrics.http_reqs.values.count : 0;
  const lines = [
    '',
    '=== LiveOps Sandbox k6 Smoke Summary ===',
    `Environment: Local`,
    `Target: ${BASE_URL}`,
    `HTTP Requests: ${reqs}`,
    `Checks Passed: ${passed}`,
    `Checks Failed: ${failed}`,
    '========================================',
    '',
  ];
  return {
    stdout: lines.join('\n'),
  };
}
