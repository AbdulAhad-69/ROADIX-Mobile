import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { adminApi } from '../services/adminApi';
import { formatBdt, formatDateTime } from '../components/AdminUi';
import type { DashboardMetrics } from '../types/admin';

const WINDOW_OPTIONS = [7, 30, 90] as const;

export function OverviewPage() {
  const [windowDays, setWindowDays] = useState<number>(30);
  const [metrics, setMetrics] = useState<DashboardMetrics | null>(null);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const loadMetrics = useCallback(async (days: number) => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const data = await adminApi.getDashboardMetrics(days);
      setMetrics(data);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Failed to load metrics.');
      setMetrics(null);
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadMetrics(windowDays);
  }, [windowDays, loadMetrics]);

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <h1 className="command-title">Operations Overview</h1>
          <p className="command-subtitle">
            Live ROADIX Bangladesh telemetry from{' '}
            <code>admin_get_dashboard_metrics</code>.
            {metrics?.generated_at
              ? ` Last updated ${formatDateTime(metrics.generated_at)}.`
              : ''}
          </p>
        </div>

        <div className="toolbar-actions">
          <div className="segmented-control" role="group" aria-label="Time window">
            {WINDOW_OPTIONS.map((days) => (
              <button
                key={days}
                type="button"
                className={`segment-btn${windowDays === days ? ' active' : ''}`}
                onClick={() => setWindowDays(days)}
                disabled={loading}
              >
                {days}d
              </button>
            ))}
          </div>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadMetrics(windowDays)}
            disabled={loading}
          >
            {loading ? 'Refreshing…' : 'Refresh'}
          </button>
        </div>
      </header>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span>{errorMsg}</span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadMetrics(windowDays)}
            disabled={loading}
          >
            Retry
          </button>
        </div>
      )}

      {loading && !metrics && (
        <div className="notice-banner notice-info" role="status">
          Loading live operations metrics…
        </div>
      )}

      {metrics && (
        <>
          <div className="metrics-grid">
            <div className="metric-card">
              <span className="status-label">Active Dispatches</span>
              <strong className="metric-value accent-warn">
                {metrics.dispatches.active}
              </strong>
              <span className="metric-sub">
                {metrics.dispatches.searching} searching for mechanic
              </span>
            </div>

            <div className="metric-card">
              <span className="status-label">Pending KYC Reviews</span>
              <strong className="metric-value accent-cobalt">
                {metrics.mechanics.pending_verifications}
              </strong>
              <span className="metric-sub">
                {metrics.mechanics.verified} verified • {metrics.mechanics.on_duty}{' '}
                on duty
              </span>
            </div>

            <div className="metric-card">
              <span className="status-label">
                Completed Rescues ({metrics.window_days}d)
              </span>
              <strong className="metric-value accent-ok">
                {metrics.dispatches.completed_in_window}
              </strong>
              <span className="metric-sub">
                {metrics.dispatches.cancelled_in_window} cancelled in window
              </span>
            </div>

            <div className="metric-card">
              <span className="status-label">
                Settled Volume ({metrics.window_days}d)
              </span>
              <strong className="metric-value">
                {formatBdt(metrics.financials.gross_volume_bdt_in_window)}
              </strong>
              <span className="metric-sub">
                {metrics.financials.completed_count_in_window} completed
                transactions
              </span>
            </div>

            <div className="metric-card">
              <span className="status-label">Total Accounts</span>
              <strong className="metric-value">{metrics.users.total}</strong>
              <span className="metric-sub">
                {metrics.users.motorists} motorists • {metrics.users.mechanics}{' '}
                mechanics • {metrics.users.admins} admins
              </span>
            </div>

            <div className="metric-card">
              <span className="status-label">Suspended Accounts</span>
              <strong className="metric-value accent-danger">
                {metrics.users.suspended}
              </strong>
              <span className="metric-sub">
                Enforced via <code>profiles.is_active</code>
              </span>
            </div>
          </div>

          <div className="quick-links-grid">
            <Link to="/kyc" className="quick-link-card">
              <span className="status-label">Queue Action</span>
              <strong>Review Pending KYC ({metrics.mechanics.pending_verifications})</strong>
              <span className="metric-sub">
                Inspect private NID & trade-license signed previews and approve or reject.
              </span>
            </Link>
            <Link to="/radar" className="quick-link-card">
              <span className="status-label">Live Ops</span>
              <strong>Open Emergency Radar ({metrics.dispatches.active} Active)</strong>
              <span className="metric-sub">
                Monitor live roadside breakdowns and on-duty verified workshops.
              </span>
            </Link>
            <Link to="/dispatches" className="quick-link-card">
              <span className="status-label">Dispatch Control</span>
              <strong>Manage Dispatches & Overrides</strong>
              <span className="metric-sub">
                Reassign searching requests, cancel stuck jobs, or audit completions.
              </span>
            </Link>
            <Link to="/audit-logs" className="quick-link-card">
              <span className="status-label">Compliance</span>
              <strong>Inspect Audit Trail</strong>
              <span className="metric-sub">
                Review every KYC document view, suspension, role update, and override.
              </span>
            </Link>
          </div>
        </>
      )}
    </section>
  );
}
