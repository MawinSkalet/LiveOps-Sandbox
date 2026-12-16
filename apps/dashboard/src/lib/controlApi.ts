import type { RuntimeMode } from './types';

export const CONTROL_API_URL =
  import.meta.env.VITE_CONTROL_API_URL || 'http://localhost:8083';

export interface ControlStatusSnapshot {
  mode: string;
  configured_weights: {
    stable_pct: number;
    candidate_pct: number;
    updated_utc: string;
  };
  active_job: {
    job_id: string;
    rps: number;
    duration_sec: number;
    max_vus: number;
    started_utc: string;
    expected_end_utc: string;
    watchdog_deadline_utc: string;
  } | null;
  cooldown_remaining_sec: number;
  daily_runs_used: number;
  daily_runs_limit: number;
}

export interface ControlActionResult {
  httpStatus: number;
  body: Record<string, unknown>;
}

function assertLiveControlAllowed(mode: RuntimeMode): void {
  if (mode === 'offline') {
    throw new Error('Offline mode is active: control-api requests are disabled.');
  }
}

async function callControlApi(
  mode: RuntimeMode,
  path: string,
  options: RequestInit = {},
): Promise<ControlActionResult> {
  assertLiveControlAllowed(mode);
  const res = await fetch(`${CONTROL_API_URL}${path}`, options);
  let body: Record<string, unknown> = {};
  try {
    body = (await res.json()) as Record<string, unknown>;
  } catch {
    body = { error_code: 'PARSE_ERROR', message: 'Non-JSON response from control-api' };
  }
  return { httpStatus: res.status, body };
}

export async function fetchControlStatus(mode: RuntimeMode): Promise<ControlStatusSnapshot> {
  const result = await callControlApi(mode, '/control/status', { method: 'GET' });
  if (result.httpStatus !== 200) {
    throw new Error(`Failed to fetch control status (HTTP ${result.httpStatus})`);
  }
  return result.body as unknown as ControlStatusSnapshot;
}

export async function shiftControlTraffic(
  mode: RuntimeMode,
  bearerToken: string,
  candidatePct: 0 | 10 | 50 | 100,
): Promise<ControlActionResult> {
  return callControlApi(mode, '/control/traffic', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${bearerToken}`,
      'X-Operator-Role': 'operator',
    },
    body: JSON.stringify({ candidate_pct: candidatePct }),
  });
}

export async function triggerControlRollback(
  mode: RuntimeMode,
  bearerToken: string,
): Promise<ControlActionResult> {
  return callControlApi(mode, '/control/rollback', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${bearerToken}`,
      'X-Operator-Role': 'operator',
    },
    body: '{}',
  });
}

export async function startControlLoadTest(
  mode: RuntimeMode,
  bearerToken: string,
): Promise<ControlActionResult> {
  return callControlApi(mode, '/control/load-test/start', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${bearerToken}`,
      'X-Operator-Role': 'operator',
    },
    body: JSON.stringify({ rps: 20, duration_sec: 90, max_vus: 10, retries: 0 }),
  });
}

export async function stopControlLoadTest(
  mode: RuntimeMode,
  bearerToken: string,
): Promise<ControlActionResult> {
  return callControlApi(mode, '/control/load-test/stop', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      Authorization: `Bearer ${bearerToken}`,
      'X-Operator-Role': 'operator',
    },
    body: '{}',
  });
}

export async function testControlUnauthorized(mode: RuntimeMode): Promise<ControlActionResult> {
  return callControlApi(mode, '/control/traffic', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ candidate_pct: 10 }),
  });
}
