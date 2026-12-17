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
    <header className="card header-card">
      <div className="header-row">
        <div className="brand-group">
          <span className="brand-icon" aria-hidden="true">
            <svg width="20" height="20" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2">
              <polyline points="22 12 18 12 15 21 9 3 6 12 2 12" />
            </svg>
          </span>
          <div>
            <h1 className="brand-title">LiveOps Sandbox</h1>
            <div className="brand-subtitle">
              Release, Canary &amp; Telemetry Portfolio Console
            </div>
          </div>
        </div>

        <div className="header-controls">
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
            {theme === 'dark' ? (
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
                <circle cx="12" cy="12" r="5" />
                <line x1="12" y1="1" x2="12" y2="3" />
                <line x1="12" y1="21" x2="12" y2="23" />
                <line x1="4.22" y1="4.22" x2="5.64" y2="5.64" />
                <line x1="18.36" y1="18.36" x2="19.78" y2="19.78" />
                <line x1="1" y1="12" x2="3" y2="12" />
                <line x1="21" y1="12" x2="23" y2="12" />
                <line x1="4.22" y1="19.78" x2="5.64" y2="18.36" />
                <line x1="18.36" y1="5.64" x2="19.78" y2="4.22" />
              </svg>
            ) : (
              <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" aria-hidden="true">
                <path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z" />
              </svg>
            )}
            {theme === 'dark' ? 'Light Theme' : 'Dark Theme'}
          </button>
        </div>
      </div>

      <div className="status-row">
        <span className={`pill mono ${mode === 'offline' ? '' : 'pill-info'}`}>
          AWS Runtime: Offline
        </span>
        <span className={`pill mono ${mode === 'local' ? 'pill-success' : ''}`}>
          {mode === 'local' ? 'Local Docker: Live' : 'Local API: Standby'}
        </span>
      </div>

      <div className="meta-strip mono">
        <span>Region Target: ap-southeast-2</span>
        <span>Out-of-Pocket Budget: THB 0</span>
        <span>Recorded Commit: {commitLabel}</span>
        <span>AWS Provisioned Resources: 0</span>
      </div>

      <nav aria-label="Dashboard sections" className="section-nav">
        <a className="nav-chip" href="#overview">Overview</a>
        <a className="nav-chip" href="#telemetry">Canary &amp; Rollback</a>
        <a className="nav-chip" href="#workspace">Session &amp; Controls</a>
        <a className="nav-chip" href="#ci-gates">CI/CD Gates</a>
        <a className="nav-chip" href="#gitops">K8s GitOps</a>
      </nav>
    </header>
  );
}
