import { useEffect, useState } from 'react';
import {
  fetchStaticJson,
  sendInvalidCheckout,
  sendOperatorFaultProbe,
  sendPublicCheckout,
  sendSpoofedFaultCheckout,
} from './lib/api';
import {
  fetchControlStatus,
  shiftControlTraffic,
  startControlLoadTest,
  stopControlLoadTest,
  testControlUnauthorized,
  triggerControlRollback,
  type ControlActionResult,
  type ControlStatusSnapshot,
} from './lib/controlApi';
import { summarizeSamples } from './lib/metrics';
import type {
  CheckoutSample,
  CiStatusDocument,
  GitOpsStatusDocument,
  RecordedEvidence,
  RuntimeMode,
  TargetRevision,
} from './lib/types';
import { HeaderBar } from './components/HeaderBar';
import { MetricsStrip } from './components/MetricsStrip';
import { PublicCheckoutPanel } from './components/PublicCheckoutPanel';
import { OperatorControlPanel } from './components/OperatorControlPanel';
import { TelemetryPanel } from './components/TelemetryPanel';
import { CiGatesPanel } from './components/CiGatesPanel';
import { GitOpsPanel } from './components/GitOpsPanel';

export function App() {
  const initialMode: RuntimeMode =
    import.meta.env.VITE_RUNTIME_MODE === 'local' ? 'local' : 'offline';

  const [mode, setMode] = useState<RuntimeMode>(initialMode);
  const [theme, setTheme] = useState<'dark' | 'light'>('dark');
  const [target, setTarget] = useState<TargetRevision>('stable');
  const [quantity, setQuantity] = useState<number>(2);
  const [operatorToken, setOperatorToken] = useState<string>(
    import.meta.env.VITE_OPERATOR_TEST_TOKEN || '',
  );
  const [controlToken, setControlToken] = useState<string>(
    import.meta.env.VITE_CONTROL_BEARER_TOKEN || '',
  );
  const [samples, setSamples] = useState<CheckoutSample[]>([]);
  const [busy, setBusy] = useState<boolean>(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const [controlStatus, setControlStatus] = useState<ControlStatusSnapshot | null>(null);
  const [controlResult, setControlResult] = useState<ControlActionResult | null>(null);
  const [controlError, setControlError] = useState<string | null>(null);

  const [recorded, setRecorded] = useState<RecordedEvidence | null>(null);
  const [ciStatus, setCiStatus] = useState<CiStatusDocument | null>(null);
  const [gitops, setGitops] = useState<GitOpsStatusDocument | null>(null);

  useEffect(() => {
    document.documentElement.setAttribute('data-theme', theme);
  }, [theme]);

  useEffect(() => {
    let active = true;
    Promise.all([
      fetchStaticJson<RecordedEvidence>('./data/recorded-evidence.json').catch(() => null),
      fetchStaticJson<CiStatusDocument>('./data/ci-status.json').catch(() => null),
      fetchStaticJson<GitOpsStatusDocument>('./data/gitops-status.json').catch(() => null),
    ]).then(([rec, ci, go]) => {
      if (!active) return;
      if (rec) setRecorded(rec);
      if (ci) setCiStatus(ci);
      if (go) setGitops(go);
    });
    return () => {
      active = false;
    };
  }, []);

  const summary = summarizeSamples(samples);
  const lastSample = samples.length > 0 ? samples[samples.length - 1] : null;

  async function runAction(action: () => Promise<CheckoutSample>) {
    setBusy(true);
    setErrorMsg(null);
    try {
      const sample = await action();
      setSamples((prev) => [...prev, sample]);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Request failed');
    } finally {
      setBusy(false);
    }
  }

  async function refreshControl() {
    setBusy(true);
    setControlError(null);
    try {
      const status = await fetchControlStatus(mode);
      setControlStatus(status);
    } catch (err) {
      setControlError(err instanceof Error ? err.message : 'Failed to reach control-api');
    } finally {
      setBusy(false);
    }
  }

  async function runControlMutation(action: () => Promise<ControlActionResult>) {
    setBusy(true);
    setControlError(null);
    try {
      const res = await action();
      setControlResult(res);
      try {
        const status = await fetchControlStatus(mode);
        setControlStatus(status);
      } catch {
        // Ignore secondary status refresh error when primary result already arrived.
      }
    } catch (err) {
      setControlError(err instanceof Error ? err.message : 'Control request failed');
    } finally {
      setBusy(false);
    }
  }

  const workspaceSection = (
    <section id="workspace" className="workspace-grid" aria-label="Checkout and Operator Controls">
      <PublicCheckoutPanel
        mode={mode}
        target={target}
        onTargetChange={setTarget}
        quantity={quantity}
        onQuantityChange={setQuantity}
        busy={busy}
        errorMsg={errorMsg}
        lastSample={lastSample}
        recorded={recorded}
        onSendCheckout={() => runAction(() => sendPublicCheckout(mode, target, quantity))}
        onSendInvalid={() => runAction(() => sendInvalidCheckout(mode, target))}
      />

      <OperatorControlPanel
        mode={mode}
        target={target}
        operatorToken={operatorToken}
        onOperatorTokenChange={setOperatorToken}
        controlToken={controlToken}
        onControlTokenChange={setControlToken}
        controlStatus={controlStatus}
        controlResult={controlResult}
        controlError={controlError}
        busy={busy}
        sampleCount={samples.length}
        onProbeFault={(probeTarget) =>
          runAction(() => sendOperatorFaultProbe(mode, probeTarget, quantity, operatorToken))
        }
        onTestSpoofedPublic={() => runAction(() => sendSpoofedFaultCheckout(mode, target, quantity))}
        onClearSamples={() => {
          setSamples([]);
          setErrorMsg(null);
        }}
        onRefreshControlStatus={refreshControl}
        onShiftCanary={() => runControlMutation(() => shiftControlTraffic(mode, controlToken, 10))}
        onRollback={() => runControlMutation(() => triggerControlRollback(mode, controlToken))}
        onStartLoadTest={() => runControlMutation(() => startControlLoadTest(mode, controlToken))}
        onStopLoadTest={() => runControlMutation(() => stopControlLoadTest(mode, controlToken))}
        onTestUnauthorized={() => runControlMutation(() => testControlUnauthorized(mode))}
      />
    </section>
  );

  return (
    <div className="app-container">
      <HeaderBar
        mode={mode}
        onModeChange={(nextMode) => {
          setErrorMsg(null);
          setControlError(null);
          setMode(nextMode);
        }}
        theme={theme}
        onToggleTheme={() => setTheme((t) => (t === 'dark' ? 'light' : 'dark'))}
        commitLabel={recorded ? recorded.commit : 'local'}
      />

      <main className="main-stack">
        <MetricsStrip mode={mode} summary={summary} recorded={recorded} />

        {mode === 'offline' ? (
          <>
            <TelemetryPanel mode={mode} samples={samples} recorded={recorded} />
            {workspaceSection}
          </>
        ) : (
          <>
            {workspaceSection}
            <TelemetryPanel mode={mode} samples={samples} recorded={recorded} />
          </>
        )}

        <CiGatesPanel ciStatus={ciStatus} />

        <GitOpsPanel gitops={gitops} />
      </main>

      <footer className="app-footer">
        <span>LiveOps Sandbox · Static Read-Only Portfolio Showcase · Zero Always-On Cloud Compute</span>
        <a
          className="link-inline"
          href="https://github.com/MawinSkalet/LiveOps-Sandbox"
          target="_blank"
          rel="noreferrer"
        >
          GitHub Repository
        </a>
      </footer>
    </div>
  );
}
export default App;
