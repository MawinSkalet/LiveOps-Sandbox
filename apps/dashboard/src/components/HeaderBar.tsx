import type { RuntimeMode } from '../lib/types';

interface HeaderBarProps {
  mode: RuntimeMode;
  onModeChange: (nextMode: RuntimeMode) => void;
  theme: 'dark' | 'light';
  onToggleTheme: () => void;
  commitLabel: string;
}

export function HeaderBar({
  mode,
  onModeChange,
  theme,
  onToggleTheme,
  commitLabel,
}: HeaderBarProps) {
  return (
    <header className="card">
      <div className="header-row">
        <div className="brand-group">
          <span className="brand-icon" aria-hidden="true">
            <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <polyline points="22 12 18 12 15 21 9 3 6 12 2 12" />
            </svg>
          </span>
          <div>
            <h1 className="brand-title">LiveOps Sandbox</h1>
            <div style={{ fontSize: '12px', color: 'var(--text-muted)' }}>
              Release, Canary &amp; Telemetry Portfolio Console
            </div>
          </div>
        </div>

        <div className="header-controls">
          <span className={`pill mono ${mode === 'offline' ? '' : 'pill-info'}`}>
            AWS Runtime: Offline
          </span>
          <span className={`pill mono ${mode === 'local' ? 'pill-success' : ''}`}>
            {mode === 'local' ? 'Local Docker: Live' : 'Local API: Standby'}
          </span>

          <div className="mode-switch" role="group" aria-label="Dashboard Runtime Mode">
            <button
              type="button"
              className="mode-btn"
              aria-pressed={mode === 'offline'}
              onClick={() => onModeChange('offline')}
            >
              Offline / Recorded
            </button>
            <button
              type="button"
              className="mode-btn"
              aria-pressed={mode === 'local'}
              onClick={() => onModeChange('local')}
            >
              Local Live
            </button>
          </div>

          <button
            type="button"
            onClick={onToggleTheme}
            aria-label={`Switch to ${theme === 'dark' ? 'light' : 'dark'} theme`}
          >
            {theme === 'dark' ? 'Light Theme' : 'Dark Theme'}
          </button>
        </div>
      </div>

      <div className="meta-strip mono">
        <span>Region Target: ap-southeast-7</span>
        <span>Out-of-Pocket Budget: THB 0</span>
        <span>Recorded Commit: {commitLabel}</span>
        <span>AWS Provisioned Resources: 0</span>
      </div>
    </header>
  );
}
