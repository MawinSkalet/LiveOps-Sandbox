export type RuntimeMode = 'offline' | 'local';
export type TargetRevision = 'stable' | 'candidate';
export type ProbeMode = 'public' | 'public_invalid' | 'public_spoof' | 'operator_fault_probe';

export interface CheckoutSample {
  id: string;
  timestampUtc: string;
  target: TargetRevision;
  endpoint: '/checkout' | '/test/checkout';
  probeMode: ProbeMode;
  httpStatus: number;
  durationMs: number;
  release: string;
  commit: string;
  executedVersion: string;
  runtime: string;
  requestId: string;
  errorCode: string | null;
  responseHeaders: Record<string, string>;
  responseBody: Record<string, unknown>;
}

export interface MetricsSummary {
  totalRequests: number;
  byRelease: Record<string, number>;
  successCount: number;
  clientErrorCount: number;
  serverErrorCount: number;
  httpErrorCount: number;
  errorRatePct: number | null;
  p95LatencyMs: number | null;
}

export interface RecordedEvidence {
  run_id: string;
  environment: string;
  commit: string;
  captured_utc: string;
  aws_session_status: string;
  aws_active_resources: number;
  cash_charged_thb: number;
  images: {
    stable: { tag: string; digest: string; failure_capable: boolean };
    candidate: { tag: string; digest: string; failure_capable: boolean };
  };
  smoke_summary: {
    tool: string;
    stable_checks_passed: number;
    stable_checks_total: number;
    candidate_checks_passed: number;
    candidate_checks_total: number;
  };
  notes: string;
}

export type GateStatus = 'pass' | 'fail' | 'skipped';

export interface CiGateRecord {
  name: string;
  status: GateStatus;
}

export interface CiRunRecord {
  run_id: number;
  commit: string;
  branch: string;
  conclusion: 'success' | 'failure';
  release_blocked: boolean;
  workflow_url: string;
  updated_utc: string;
  gates: CiGateRecord[];
}

export interface CiStatusDocument {
  status_source: string;
  pending_github_actions: boolean;
  current: CiRunRecord;
  reference_blocked_example: CiRunRecord;
}

export interface GitOpsSelfHealEvent {
  detected_utc: string;
  resolved_utc: string;
  reason: string;
}

export interface GitOpsStatusDocument {
  cluster_mode: 'sleeping' | 'kind-local' | 'eks-ap-southeast-2';
  desired: {
    git_commit: string;
    path: string;
    image_digest: string;
    replicas: number;
  };
  live: {
    sync_status: 'Synced' | 'OutOfSync' | 'Unknown';
    health_status: string;
    image_digest: string;
    replicas: number;
    drift_detected: boolean;
  };
  last_sync_utc: string;
  self_heal_events: GitOpsSelfHealEvent[];
  note?: string;
}
