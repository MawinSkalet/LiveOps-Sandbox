import { cleanup, fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import App from '../App';
import { CiGatesPanel } from '../components/CiGatesPanel';
import { GitOpsPanel } from '../components/GitOpsPanel';
import type { CiStatusDocument, GitOpsStatusDocument, RecordedEvidence } from '../lib/types';

const MOCK_RECORDED: RecordedEvidence = {
  run_id: 'local-phase1a-20261216T130507Z',
  environment: 'Local (Docker Desktop)',
  commit: '1bb0329',
  captured_utc: '2026-12-16T13:05:07Z',
  aws_session_status: 'not_yet_run',
  aws_active_resources: 0,
  cash_charged_thb: 0,
  images: {
    stable: {
      tag: 'liveops-demo-api:v1.0.0-stable',
      digest: 'sha256:c4983e8500fc8da190ed9188a26c42943d6352b5ec01ec409f958f4d48e42ed2',
      failure_capable: false,
    },
    candidate: {
      tag: 'liveops-demo-api:v1.1.0-candidate',
      digest: 'sha256:9413350579de2807f01dbaf4631c44d6a9955d6343c094b450a6274f37dc1c6b',
      failure_capable: true,
    },
  },
  smoke_summary: {
    tool: 'grafana/k6:latest',
    stable_checks_passed: 19,
    stable_checks_total: 19,
    candidate_checks_passed: 19,
    candidate_checks_total: 19,
  },
  notes: 'Local only.',
};

const MOCK_CI: CiStatusDocument = {
  status_source: 'local-baseline',
  pending_github_actions: true,
  current: {
    run_id: 0,
    commit: '21dac15',
    branch: 'main',
    conclusion: 'success',
    release_blocked: false,
    workflow_url: 'https://github.com/MawinSkalet/LiveOps-Sandbox/actions',
    updated_utc: '2026-12-16T13:05:07Z',
    gates: [
      { name: 'Go Test (Local Container)', status: 'pass' },
      { name: 'k6 Smoke (Stable & Candidate)', status: 'pass' },
    ],
  },
  reference_blocked_example: {
    run_id: 0,
    commit: 'example-pr',
    branch: 'pr-demo-secret-leak',
    conclusion: 'failure',
    release_blocked: true,
    workflow_url: 'https://github.com/MawinSkalet/LiveOps-Sandbox/actions',
    updated_utc: '2026-12-16T12:25:00Z',
    gates: [
      { name: 'Go Test', status: 'pass' },
      { name: 'Gitleaks', status: 'fail' },
    ],
  },
};

const MOCK_GITOPS: GitOpsStatusDocument = {
  cluster_mode: 'sleeping',
  desired: {
    git_commit: '21dac15',
    path: 'gitops/apps/demo-api',
    image_digest: 'sha256:c4983e85',
    replicas: 2,
  },
  live: {
    sync_status: 'Unknown',
    health_status: 'Sleeping',
    image_digest: 'none',
    replicas: 0,
    drift_detected: false,
  },
  last_sync_utc: 'unavailable',
  self_heal_events: [],
};

describe('LiveOps Sandbox Dashboard', () => {
  let fetchMock: ReturnType<typeof vi.fn>;
  let loadStartAttempts: number;

  beforeEach(() => {
    loadStartAttempts = 0;
    fetchMock = vi.fn(async (input: RequestInfo | URL, init?: RequestInit) => {
      const url = String(input);
      if (url.endsWith('recorded-evidence.json')) {
        return new Response(JSON.stringify(MOCK_RECORDED), { status: 200 });
      }
      if (url.endsWith('ci-status.json')) {
        return new Response(JSON.stringify(MOCK_CI), { status: 200 });
      }
      if (url.endsWith('gitops-status.json')) {
        return new Response(JSON.stringify(MOCK_GITOPS), { status: 200 });
      }
      if (url === 'http://localhost:8081/checkout') {
        return new Response(
          JSON.stringify({
            status: 'approved',
            order_id: 'ord_test123',
            sku: 'LIVEOPS-PASS-01',
            quantity: 2,
            total_thb: 980,
            release: 'v1.0.0-stable',
            commit: '21dac15',
            executed_version: 'v1.0.0-stable',
            runtime: 'local',
            request_id: 'req_test123',
          }),
          {
            status: 200,
            headers: {
              'Content-Type': 'application/json',
              'X-Request-Id': 'req_test123',
              'X-Release-Version': 'v1.0.0-stable',
              'X-Git-Commit': '21dac15',
              'X-Runtime-Env': 'local',
              'X-Executed-Version': 'v1.0.0-stable',
            },
          },
        );
      }
      if (url === 'http://localhost:8083/control/status') {
        return new Response(
          JSON.stringify({
            mode: 'local',
            configured_weights: { stable_pct: 100, candidate_pct: 0, updated_utc: '2026-12-16T14:00:00Z' },
            active_job:
              loadStartAttempts > 0
                ? {
                    job_id: 'k6_mock01',
                    rps: 20,
                    duration_sec: 90,
                    max_vus: 10,
                    started_utc: '2026-12-16T14:00:00Z',
                    expected_end_utc: '2026-12-16T14:01:30Z',
                    watchdog_deadline_utc: '2026-12-16T14:03:00Z',
                  }
                : null,
            cooldown_remaining_sec: 0,
            daily_runs_used: loadStartAttempts > 0 ? 1 : 0,
            daily_runs_limit: 10,
          }),
          { status: 200 },
        );
      }
      if (url === 'http://localhost:8083/control/traffic') {
        const headers = (init?.headers ?? {}) as Record<string, string>;
        if (!headers.Authorization) {
          return new Response(
            JSON.stringify({
              error_code: 'UNAUTHORIZED',
              message: 'missing or invalid bearer token',
            }),
            { status: 401 },
          );
        }
        return new Response(
          JSON.stringify({
            status: 'updated',
            configured_weights: { stable_pct: 90, candidate_pct: 10, updated_utc: '2026-12-16T14:00:00Z' },
          }),
          { status: 200 },
        );
      }
      if (url === 'http://localhost:8083/control/load-test/start') {
        loadStartAttempts += 1;
        if (loadStartAttempts > 1) {
          return new Response(
            JSON.stringify({
              error_code: 'JOB_ALREADY_RUNNING',
              message: 'a bounded load test job is already running',
            }),
            { status: 409 },
          );
        }
        return new Response(
          JSON.stringify({
            status: 'started',
            job: { job_id: 'k6_mock01', rps: 20, duration_sec: 90, max_vus: 10 },
          }),
          { status: 202 },
        );
      }
      throw new Error(`Unexpected fetch URL in test: ${url}`);
    });
    vi.stubGlobal('fetch', fetchMock);
  });

  afterEach(() => {
    cleanup();
    vi.unstubAllGlobals();
  });

  it('starts in Offline mode with zero AWS/local API/control requests and displays recorded evidence', async () => {
    render(<App />);

    expect(await screen.findByText(/AWS Runtime: Offline/i)).toBeInTheDocument();
    expect(await screen.findByText(/Commit 1bb0329 @ 2026-12-16T13:05:07Z/i)).toBeInTheDocument();
    expect(screen.getByText(/Operator fault probes, traffic shifting, and load tests are disabled/i)).toBeInTheDocument();

    const calledUrls = fetchMock.mock.calls.map((c) => String(c[0]));
    expect(calledUrls.every((u) => u.startsWith('./data/'))).toBe(true);
    expect(
      calledUrls.some(
        (u) => u.includes('8081') || u.includes('8082') || u.includes('8083') || u.includes('amazonaws'),
      ),
    ).toBe(false);
  });

  it('shows empty state in Local Live mode and records real checkout metrics on click', async () => {
    render(<App />);
    await screen.findByText(/Commit 1bb0329/i);

    fireEvent.click(screen.getByRole('button', { name: 'Local Live' }));

    expect(screen.getByText(/Awaiting first local request/i)).toBeInTheDocument();
    expect(screen.getByText(/Empty state: no samples recorded yet/i)).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: 'Send Checkout (200)' }));

    await waitFor(() => {
      expect(screen.getByText(/HTTP 200 · v1.0.0-stable/i)).toBeInTheDocument();
    });
    expect(screen.getByText(/v1.0.0-stable: 1/i)).toBeInTheDocument();
    expect(screen.getByText(/Measured across local samples/i)).toBeInTheDocument();
  });

  it('handles control-api unauthorized (401) and duplicate start (409) cleanly in Local Live mode', async () => {
    render(<App />);
    await screen.findByText(/Commit 1bb0329/i);

    fireEvent.click(screen.getByRole('button', { name: 'Local Live' }));

    fireEvent.click(screen.getByRole('button', { name: 'Test Unauthorized (401)' }));
    await waitFor(() => {
      expect(screen.getByText(/HTTP 401 · UNAUTHORIZED/i)).toBeInTheDocument();
    });

    fireEvent.change(screen.getByLabelText(/Control Bearer Token/i), {
      target: { value: 'local-dev-control-token' },
    });

    fireEvent.click(screen.getByRole('button', { name: 'Start Bounded k6 (20 RPS / 90s)' }));
    await waitFor(() => {
      expect(screen.getByText(/HTTP 202 · started/i)).toBeInTheDocument();
    });

    fireEvent.click(screen.getByRole('button', { name: 'Start Bounded k6 (20 RPS / 90s)' }));
    await waitFor(() => {
      expect(screen.getByText(/HTTP 409 · JOB_ALREADY_RUNNING/i)).toBeInTheDocument();
    });
  });

  it('renders read-only CI/CD gates including blocked-release state without trigger buttons', () => {
    render(<CiGatesPanel ciStatus={MOCK_CI} />);

    expect(screen.getByText('Go Test (Local Container)')).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: /trigger|deploy|run ci/i })).not.toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: 'Blocked-Release Example' }));
    expect(screen.getByText(/RELEASE BLOCKED \(FAILURE\)/i)).toBeInTheDocument();
    expect(screen.getByText('FAIL')).toBeInTheDocument();
  });

  it('renders Phase 2 GitOps sleeping state and Desired vs Live cards honestly', () => {
    render(<GitOpsPanel gitops={MOCK_GITOPS} />);

    expect(screen.getByText(/Cluster Sleeping · FinOps \(\$0\.00\/hr\)/i)).toBeInTheDocument();
    expect(screen.getByText(/Desired State \(Git\)/i)).toBeInTheDocument();
    expect(screen.getByText(/Live Cluster State \(Argo CD\)/i)).toBeInTheDocument();
    expect(screen.getByText(/Sync: Unknown/i)).toBeInTheDocument();
  });
});
