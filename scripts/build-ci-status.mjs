#!/usr/bin/env node
import fs from 'node:fs';
import path from 'node:path';

const ALLOWED_STATUSES = new Set(['pass', 'fail', 'skipped']);

function parseArgs(argv) {
  const args = {
    out: 'ci-status.json',
    runId: 0,
    commit: 'local',
    branch: 'main',
    workflowUrl: '',
    gates: [],
  };

  for (let i = 0; i < argv.length; i += 1) {
    const token = argv[i];
    if (token === '--out' && i + 1 < argv.length) {
      args.out = argv[++i];
    } else if (token === '--run-id' && i + 1 < argv.length) {
      const parsed = Number.parseInt(argv[++i], 10);
      if (!Number.isFinite(parsed) || parsed < 0) {
        throw new Error('Invalid --run-id value');
      }
      args.runId = parsed;
    } else if (token === '--commit' && i + 1 < argv.length) {
      args.commit = argv[++i].trim();
    } else if (token === '--branch' && i + 1 < argv.length) {
      args.branch = argv[++i].trim();
    } else if (token === '--workflow-url' && i + 1 < argv.length) {
      args.workflowUrl = argv[++i].trim();
    } else if (token === '--gate' && i + 1 < argv.length) {
      args.gates.push(parseGate(argv[++i]));
    } else {
      throw new Error(`Unknown or incomplete argument: ${token}`);
    }
  }

  if (args.gates.length === 0) {
    throw new Error('At least one --gate "<Name>=<pass|fail|skipped>" argument is required');
  }

  return args;
}

function parseGate(raw) {
  const idx = raw.lastIndexOf('=');
  if (idx <= 0 || idx === raw.length - 1) {
    throw new Error(`Invalid gate format "${raw}". Expected "<Name>=<pass|fail|skipped>"`);
  }
  const name = raw.slice(0, idx).trim();
  const status = raw.slice(idx + 1).trim().toLowerCase();
  if (!ALLOWED_STATUSES.has(status)) {
    throw new Error(`Invalid status "${status}" for gate "${name}". Allowed: pass, fail, skipped`);
  }
  return { name, status };
}

function formatSummaryMarkdown(payload) {
  const lines = [
    '### LiveOps Sandbox CI/CD Gate Summary',
    '',
    `- **Run ID:** \`${payload.run_id}\``,
    `- **Commit:** \`${payload.commit}\` (\`${payload.branch}\`)`,
    `- **Conclusion:** \`${payload.conclusion}\``,
    `- **Release Blocked:** \`${payload.release_blocked}\``,
    `- **Updated (UTC):** \`${payload.updated_utc}\``,
    '',
    '| Gate | Status |',
    '| --- | --- |',
  ];

  for (const gate of payload.gates) {
    lines.push(`| ${gate.name} | \`${gate.status.toUpperCase()}\` |`);
  }

  lines.push('');
  return lines.join('\n');
}

function main() {
  const args = parseArgs(process.argv.slice(2));
  const releaseBlocked = args.gates.some((g) => g.status === 'fail');
  const conclusion = releaseBlocked ? 'failure' : 'success';

  const payload = {
    run_id: args.runId,
    commit: args.commit,
    branch: args.branch,
    conclusion,
    release_blocked: releaseBlocked,
    workflow_url: args.workflowUrl,
    updated_utc: new Date().toISOString().replace(/\.\d{3}Z$/, 'Z'),
    gates: args.gates,
  };

  const outPath = path.resolve(args.out);
  fs.mkdirSync(path.dirname(outPath), { recursive: true });
  fs.writeFileSync(outPath, JSON.stringify(payload, null, 2) + '\n', 'utf8');

  process.stdout.write(formatSummaryMarkdown(payload));
}

try {
  main();
} catch (err) {
  console.error(`Error: ${err instanceof Error ? err.message : String(err)}`);
  process.exit(1);
}
