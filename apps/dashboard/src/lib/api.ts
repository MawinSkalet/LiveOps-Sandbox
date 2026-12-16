import type { CheckoutSample, ProbeMode, RuntimeMode, TargetRevision } from './types';

export const PRODUCT_CATALOG = {
  sku: 'LIVEOPS-PASS-01',
  name: 'LiveOps Flash Workshop Pass',
  unitPriceThb: 490,
  currency: 'THB',
  maxQuantity: 5,
} as const;

export const LOCAL_API_URLS: Record<TargetRevision, string> = {
  stable: import.meta.env.VITE_STABLE_API_URL || 'http://localhost:8081',
  candidate: import.meta.env.VITE_CANDIDATE_API_URL || 'http://localhost:8082',
};

const STANDARD_HEADER_NAMES = [
  'X-Request-Id',
  'X-Release-Version',
  'X-Git-Commit',
  'X-Runtime-Env',
  'X-Executed-Version',
] as const;

function assertLiveAllowed(mode: RuntimeMode): void {
  if (mode === 'offline') {
    throw new Error('Offline mode is active: live API requests are disabled.');
  }
}

function extractStandardHeaders(headers: Headers): Record<string, string> {
  const result: Record<string, string> = {};
  for (const name of STANDARD_HEADER_NAMES) {
    const val = headers.get(name);
    if (val) {
      result[name] = val;
    }
  }
  return result;
}

async function executeCheckoutCall(params: {
  mode: RuntimeMode;
  target: TargetRevision;
  endpoint: '/checkout' | '/test/checkout';
  probeMode: ProbeMode;
  payload: Record<string, unknown>;
  extraHeaders?: Record<string, string>;
}): Promise<CheckoutSample> {
  assertLiveAllowed(params.mode);

  const baseUrl = LOCAL_API_URLS[params.target];
  const url = `${baseUrl}${params.endpoint}`;
  const start = performance.now();

  const res = await fetch(url, {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      ...(params.extraHeaders ?? {}),
    },
    body: JSON.stringify(params.payload),
  });

  const durationMs = Number((performance.now() - start).toFixed(2));
  let body: Record<string, unknown> = {};
  try {
    body = (await res.json()) as Record<string, unknown>;
  } catch {
    body = { status: 'parse_error', message: 'Non-JSON response returned by endpoint' };
  }

  const responseHeaders = extractStandardHeaders(res.headers);
  const release =
    responseHeaders['X-Release-Version'] ||
    (typeof body.release === 'string' ? body.release : params.target);
  const commit =
    responseHeaders['X-Git-Commit'] ||
    (typeof body.commit === 'string' ? body.commit : 'unknown');
  const executedVersion =
    responseHeaders['X-Executed-Version'] ||
    (typeof body.executed_version === 'string' ? body.executed_version : release);
  const runtime =
    responseHeaders['X-Runtime-Env'] ||
    (typeof body.runtime === 'string' ? body.runtime : 'local');
  const requestId =
    responseHeaders['X-Request-Id'] ||
    (typeof body.request_id === 'string' ? body.request_id : `client_${Date.now()}`);
  const errorCode = typeof body.error_code === 'string' ? body.error_code : null;

  return {
    id: `${requestId}_${Math.random().toString(36).slice(2, 7)}`,
    timestampUtc: new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),
    target: params.target,
    endpoint: params.endpoint,
    probeMode: params.probeMode,
    httpStatus: res.status,
    durationMs,
    release,
    commit,
    executedVersion,
    runtime,
    requestId,
    errorCode,
    responseHeaders,
    responseBody: body,
  };
}

export async function sendPublicCheckout(
  mode: RuntimeMode,
  target: TargetRevision,
  quantity: number,
): Promise<CheckoutSample> {
  return executeCheckoutCall({
    mode,
    target,
    endpoint: '/checkout',
    probeMode: 'public',
    payload: { sku: PRODUCT_CATALOG.sku, quantity },
  });
}

export async function sendInvalidCheckout(
  mode: RuntimeMode,
  target: TargetRevision,
): Promise<CheckoutSample> {
  return executeCheckoutCall({
    mode,
    target,
    endpoint: '/checkout',
    probeMode: 'public_invalid',
    payload: { sku: PRODUCT_CATALOG.sku, quantity: 99 },
  });
}

export async function sendSpoofedFaultCheckout(
  mode: RuntimeMode,
  target: TargetRevision,
  quantity: number,
): Promise<CheckoutSample> {
  return executeCheckoutCall({
    mode,
    target,
    endpoint: '/checkout',
    probeMode: 'public_spoof',
    payload: { sku: PRODUCT_CATALOG.sku, quantity },
    extraHeaders: {
      'X-LiveOps-Fault-Mode': 'checkout-500',
    },
  });
}

export async function sendOperatorFaultProbe(
  mode: RuntimeMode,
  target: TargetRevision,
  quantity: number,
  operatorToken: string,
): Promise<CheckoutSample> {
  return executeCheckoutCall({
    mode,
    target,
    endpoint: '/test/checkout',
    probeMode: 'operator_fault_probe',
    payload: { sku: PRODUCT_CATALOG.sku, quantity },
    extraHeaders: {
      'X-LiveOps-Fault-Mode': 'checkout-500',
      'X-LiveOps-Test-Token': operatorToken,
    },
  });
}

export async function fetchStaticJson<T>(relativePath: string): Promise<T> {
  const res = await fetch(relativePath);
  if (!res.ok) {
    throw new Error(`Failed to load ${relativePath} (HTTP ${res.status})`);
  }
  return (await res.json()) as T;
}
