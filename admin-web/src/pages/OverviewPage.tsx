import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { adminApi } from '../services/adminApi';
import { formatBdt, formatDateTime } from '../components/AdminUi';
import {
  IconAlert,
  IconArrowRight,
  IconAudit,
  IconDispatches,
  IconKyc,
  IconRadar,
  IconRefresh,
} from '../components/Icons';
import type { DashboardMetrics } from '../types/admin';

const WINDOW_OPTIONS = [7, 30, 90] as const;
const RULER_COUNT = 32;
const RING_TICKS = 48;

function DottedTrack({
  ratio,
  ok = false,
}: {
  ratio: number;
  ok?: boolean;
}) {
  const clamped = Math.max(0.06, Math.min(0.94, ratio));
  return (
    <div className="mira-dot-track" aria-hidden="true">
      {Array.from({ length: 16 }, (_, i) => (
        <span
          key={i}
          className={`mira-dot${i >= 3 && i <= 11 ? ' in-range' : ''}`}
        />
      ))}
      <span
        className={`mira-dot-marker${ok ? ' ok' : ''}`}
        style={{ left: `${Math.round(clamped * 100)}%` }}
      />
    </div>
  );
}

function RadialTickGauge({
  ratio,
  centerValue,
}: {
  ratio: number;
  centerValue: string;
}) {
  const clamped = Math.max(0, Math.min(1, ratio));
  const activeTicks = Math.round(clamped * RING_TICKS);

  return (
    <svg width={118} height={118} viewBox="0 0 120 120" aria-hidden="true">
      {Array.from({ length: RING_TICKS }, (_, i) => {
        const angle = (i / RING_TICKS) * 360 - 90;
        const isActive = i < activeTicks;
        return (
          <line
            key={i}
            x1="60"
            y1="10"
            x2="60"
            y2="20"
            stroke={isActive ? (i > activeTicks * 0.72 ? '#dc2626' : '#0f110f') : '#e5e5e2'}
            strokeWidth={isActive ? 2.6 : 1.8}
            strokeLinecap="round"
            transform={`rotate(${angle} 60 60)`}
          />
        );
      })}
      <text
        x="60"
        y="65"
        textAnchor="middle"
        fill="#0f110f"
        fontSize="26"
        fontWeight="300"
        fontFamily="Geist, sans-serif"
      >
        {centerValue}
      </text>
    </svg>
  );
}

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

  const totalMechanics = Math.max(1, metrics?.mechanics.verified ?? 0);
  const onDutyRatio = metrics ? metrics.mechanics.on_duty / totalMechanics : 0;
  const activeTickIdx = Math.min(
    RULER_COUNT - 1,
    Math.max(
      2,
      Math.round(
        ((metrics?.financials.completed_count_in_window ?? 0) /
          Math.max(
            5,
            (metrics?.dispatches.completed_in_window ?? 0) +
              (metrics?.dispatches.active ?? 0),
          )) *
          (RULER_COUNT - 1),
      ),
    ),
  );

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <span className="mira-eyebrow">
            <span className="mira-eyebrow-dot ok" aria-hidden="true" />
            Live telemetry ·{' '}
            {metrics?.generated_at
              ? formatDateTime(metrics.generated_at)
              : 'Bangladesh network'}
          </span>
          <h1 className="command-title">
            Operations command.{' '}
            <span className="title-muted">Live across Bangladesh.</span>
          </h1>
        </div>

        <div className="toolbar-actions" style={{ gap: 20 }}>
          {metrics && (
            <div className="mira-tally-group" aria-label="Live summary tally">
              <div className="mira-tally-item">
                <span className="mira-tally-num">{metrics.dispatches.active}</span>
                <span className="mira-tally-label">
                  <span className="tiny-dot amber" /> Active
                </span>
              </div>
              <div className="mira-tally-item">
                <span className="mira-tally-num">{metrics.mechanics.verified}</span>
                <span className="mira-tally-label">
                  <span className="tiny-dot ok" /> Verified
                </span>
              </div>
              <div className="mira-tally-item">
                <span className="mira-tally-num">
                  {metrics.mechanics.pending_verifications}
                </span>
                <span className="mira-tally-label">
                  <span className="tiny-dot crimson" /> Pending KYC
                </span>
              </div>
            </div>
          )}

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
              className="secondary-button compact-button with-icon"
              onClick={() => void loadMetrics(windowDays)}
              disabled={loading}
            >
              <IconRefresh size={14} />
              <span>{loading ? 'Syncing…' : 'Refresh'}</span>
            </button>
          </div>
        </div>
      </header>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span className="notice-inline">
            <IconAlert size={16} />
            {errorMsg}
          </span>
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
          <div className="mira-bento-top">
            <div className="mira-card">
              <div className="mira-card-head">
                <div>
                  <h2 className="mira-card-title">Operations pulse</h2>
                  <p className="mira-card-sub">
                    Key roadside metrics from <code>admin_get_dashboard_metrics</code>.
                  </p>
                </div>
                <Link to="/dispatches" className="mira-ghost-pill">
                  See all dispatches
                </Link>
              </div>

              <div className="mira-mini-grid">
                <div className="mira-mini-card">
                  <div className="mira-mini-top">
                    <span className="mira-mini-cat">Dispatch</span>
                    <span className={`pill-badge ${metrics.dispatches.active > 0 ? 'pill-warn' : 'pill-ok'}`}>
                      {metrics.dispatches.active > 0 ? 'Live' : 'Clear'}
                    </span>
                  </div>
                  <div className="mira-mini-num-row">
                    <span className="mira-mini-num">{metrics.dispatches.active}</span>
                    <span className="mira-mini-unit">open</span>
                  </div>
                  <div className="mira-mini-label">
                    {metrics.dispatches.searching} searching now
                  </div>
                  <DottedTrack ratio={Math.min(0.9, metrics.dispatches.active / 10)} />
                </div>

                <div className="mira-mini-card">
                  <div className="mira-mini-top">
                    <span className="mira-mini-cat">KYC Queue</span>
                    <span className={`pill-badge ${metrics.mechanics.pending_verifications > 0 ? 'pill-danger' : 'pill-ok'}`}>
                      {metrics.mechanics.pending_verifications > 0 ? 'Review' : 'Clear'}
                    </span>
                  </div>
                  <div className="mira-mini-num-row">
                    <span className="mira-mini-num">
                      {metrics.mechanics.pending_verifications}
                    </span>
                    <span className="mira-mini-unit">docs</span>
                  </div>
                  <div className="mira-mini-label">
                    {metrics.mechanics.verified} verified workshops
                  </div>
                  <DottedTrack
                    ratio={Math.min(0.92, metrics.mechanics.pending_verifications / 8)}
                  />
                </div>

                <div className="mira-mini-card">
                  <div className="mira-mini-top">
                    <span className="mira-mini-cat">Completed</span>
                    <span className="pill-badge pill-ok">{metrics.window_days}d</span>
                  </div>
                  <div className="mira-mini-num-row">
                    <span className="mira-mini-num">
                      {metrics.dispatches.completed_in_window}
                    </span>
                    <span className="mira-mini-unit">jobs</span>
                  </div>
                  <div className="mira-mini-label">
                    {metrics.dispatches.cancelled_in_window} cancelled
                  </div>
                  <DottedTrack ratio={0.58} ok />
                </div>

                <div className="mira-mini-card">
                  <div className="mira-mini-top">
                    <span className="mira-mini-cat">Accounts</span>
                    <span className={`pill-badge ${metrics.users.suspended > 0 ? 'pill-danger' : 'pill-neutral'}`}>
                      {metrics.users.suspended > 0 ? 'Watch' : 'Healthy'}
                    </span>
                  </div>
                  <div className="mira-mini-num-row">
                    <span className="mira-mini-num">{metrics.users.suspended}</span>
                    <span className="mira-mini-unit">paused</span>
                  </div>
                  <div className="mira-mini-label">
                    of {metrics.users.total} total profiles
                  </div>
                  <DottedTrack
                    ratio={metrics.users.total > 0 ? metrics.users.suspended / metrics.users.total : 0.1}
                    ok={metrics.users.suspended === 0}
                  />
                </div>
              </div>
            </div>

            <div className="mira-dark-card">
              <div className="mira-dark-glow" aria-hidden="true" />
              <div className="mira-card-head">
                <div>
                  <h2 className="mira-dark-title">Settled volume</h2>
                  <p className="mira-dark-sub">
                    {metrics.financials.completed_count_in_window} verified
                    settlement{metrics.financials.completed_count_in_window === 1 ? '' : 's'}{' '}
                    across aamarPay and cash collections.
                  </p>
                </div>
                <span className="mira-dark-pill">{metrics.window_days}d window</span>
              </div>

              <div className="mira-hero-metric">
                <span className="mira-hero-num">
                  {formatBdt(metrics.financials.gross_volume_bdt_in_window)}
                </span>
                <span className="mira-hero-unit">BDT gross</span>
              </div>

              <div className="mira-ruler-wrap" aria-hidden="true">
                <div className="mira-ruler-ticks">
                  {Array.from({ length: RULER_COUNT }, (_, idx) => (
                    <span
                      key={idx}
                      className={`mira-tick${idx === activeTickIdx ? ' active' : idx % 5 === 0 ? ' major' : ''}`}
                    />
                  ))}
                </div>
                <div className="mira-ruler-labels">
                  <span>0</span>
                  <span>25%</span>
                  <span>50%</span>
                  <span>75%</span>
                  <span>100%</span>
                </div>
              </div>
            </div>
          </div>

          <div className="mira-bento-bottom">
            <div className="mira-card">
              <div className="mira-card-head">
                <div>
                  <h2 className="mira-card-title">Workshop readiness</h2>
                  <p className="mira-card-sub">Verified mechanics on active duty.</p>
                </div>
                <span className="pill-badge pill-ok">
                  {metrics.mechanics.on_duty > 0 ? 'Online' : 'Standby'}
                </span>
              </div>

              <div className="mira-radial-wrap">
                <RadialTickGauge
                  ratio={onDutyRatio}
                  centerValue={`${Math.round(onDutyRatio * 100)}%`}
                />
                <div className="mira-radial-stats">
                  <div className="mira-stat-line">
                    <span className="mira-stat-label">On duty now</span>
                    <span className="mira-stat-val">{metrics.mechanics.on_duty}</span>
                  </div>
                  <div className="mira-stat-line">
                    <span className="mira-stat-label">Verified workshops</span>
                    <span className="mira-stat-val">{metrics.mechanics.verified}</span>
                  </div>
                </div>
              </div>
            </div>

            <div className="mira-card">
              <div className="mira-card-head">
                <div>
                  <h2 className="mira-card-title">Priority actions</h2>
                  <p className="mira-card-sub">Jump directly into active queues.</p>
                </div>
              </div>

              <div className="mira-action-list">
                <Link to="/kyc" className="mira-action-row">
                  <span className="mira-action-left">
                    <span className="mira-action-circle">
                      <IconKyc size={14} />
                    </span>
                    <span className="mira-action-text">Review pending KYC</span>
                  </span>
                  <span className="mira-action-meta">
                    {metrics.mechanics.pending_verifications}
                  </span>
                </Link>

                <Link to="/radar" className="mira-action-row">
                  <span className="mira-action-left">
                    <span className="mira-action-circle">
                      <IconRadar size={14} />
                    </span>
                    <span className="mira-action-text">Open emergency radar</span>
                  </span>
                  <span className="mira-action-meta">
                    {metrics.dispatches.active}
                  </span>
                </Link>

                <Link to="/dispatches" className="mira-action-row">
                  <span className="mira-action-left">
                    <span className="mira-action-circle">
                      <IconDispatches size={14} />
                    </span>
                    <span className="mira-action-text">Dispatch overrides</span>
                  </span>
                  <span className="mira-action-meta">
                    {metrics.dispatches.searching}
                  </span>
                </Link>

                <Link to="/audit-logs" className="mira-action-row">
                  <span className="mira-action-left">
                    <span className="mira-action-circle">
                      <IconAudit size={14} />
                    </span>
                    <span className="mira-action-text">Inspect audit trail</span>
                  </span>
                  <span className="mira-action-meta">log</span>
                </Link>
              </div>
            </div>

            <div className="mira-card">
              <div className="mira-card-head">
                <div>
                  <h2 className="mira-card-title">Platform roster</h2>
                  <p className="mira-card-sub">
                    Role breakdown enforced via <code>profiles.role</code>.
                  </p>
                </div>
              </div>

              <div className="mira-roster-list">
                <div className="mira-roster-row">
                  <span className="mira-roster-left">
                    <span className="tiny-dot" /> Total accounts
                  </span>
                  <span className="mira-roster-val">{metrics.users.total}</span>
                </div>
                <div className="mira-roster-row">
                  <span className="mira-roster-left">
                    <span className="tiny-dot ok" /> Motorists
                  </span>
                  <span className="mira-roster-val">{metrics.users.motorists}</span>
                </div>
                <div className="mira-roster-row">
                  <span className="mira-roster-left">
                    <span className="tiny-dot amber" /> Mechanics
                  </span>
                  <span className="mira-roster-val">{metrics.users.mechanics}</span>
                </div>
                <div className="mira-roster-row">
                  <span className="mira-roster-left">
                    <span className="tiny-dot crimson" /> Administrators
                  </span>
                  <span className="mira-roster-val">{metrics.users.admins}</span>
                </div>
              </div>

              <Link to="/users" className="mira-dark-cta-pill">
                <span>Open user directory</span>
                <span className="mira-cta-arrow-circle" aria-hidden="true">
                  <IconArrowRight size={14} />
                </span>
              </Link>
            </div>
          </div>
        </>
      )}
    </section>
  );
}
