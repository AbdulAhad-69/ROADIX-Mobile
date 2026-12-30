import { useCallback, useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { adminApi } from '../services/adminApi';
import { formatDateTime, StatusBadge } from '../components/AdminUi';
import type { ActiveMechanicRow, AdminDispatchRow } from '../types/admin';

type DutyFilter = 'all' | 'on_duty' | 'active_job' | 'offline';

export function LiveRadarPage() {
  const [mechanics, setMechanics] = useState<ActiveMechanicRow[]>([]);
  const [activeDispatches, setActiveDispatches] = useState<AdminDispatchRow[]>(
    [],
  );
  const [dutyFilter, setDutyFilter] = useState<DutyFilter>('all');
  const [autoRefresh, setAutoRefresh] = useState(false);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [lastSyncedAt, setLastSyncedAt] = useState<string | null>(null);

  const loadRadar = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const [mechRows, dispatchRows] = await Promise.all([
        adminApi.listActiveMechanics({ limit: 150, offset: 0 }),
        adminApi.listDispatches({ status: 'active', limit: 50, offset: 0 }),
      ]);
      setMechanics(mechRows);
      setActiveDispatches(dispatchRows);
      setLastSyncedAt(new Date().toISOString());
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to load live radar data.',
      );
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadRadar();
  }, [loadRadar]);

  useEffect(() => {
    if (!autoRefresh) return;
    const timer = window.setInterval(() => {
      void loadRadar();
    }, 15_000);
    return () => window.clearInterval(timer);
  }, [autoRefresh, loadRadar]);

  const filteredMechanics = mechanics.filter((m) => {
    if (dutyFilter === 'on_duty') return m.is_on_duty;
    if (dutyFilter === 'active_job') return m.has_active_job;
    if (dutyFilter === 'offline') return !m.is_on_duty;
    return true;
  });

  const onDutyCount = mechanics.filter((m) => m.is_on_duty).length;
  const activeJobCount = mechanics.filter((m) => m.has_active_job).length;

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <span className="mira-eyebrow">
            <span className="mira-eyebrow-dot amber" aria-hidden="true" />
            Live operations
          </span>
          <h1 className="command-title">
            Emergency radar.{' '}
            <span className="title-muted">Active rescues &amp; workshops.</span>
          </h1>
          <p className="command-subtitle">
            Real-time verified workshops (<code>admin_list_active_mechanics</code>)
            and open roadside rescues (<code>admin_list_dispatches</code>).
            {lastSyncedAt ? ` Synced ${formatDateTime(lastSyncedAt)}.` : ''}
          </p>
        </div>
        <div className="toolbar-actions">
          <label className="toggle-pill">
            <input
              type="checkbox"
              checked={autoRefresh}
              onChange={(e) => setAutoRefresh(e.target.checked)}
            />
            <span>Auto-refresh (15s)</span>
          </label>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadRadar()}
            disabled={loading}
          >
            {loading ? 'Syncing…' : 'Sync Now'}
          </button>
        </div>
      </header>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span>{errorMsg}</span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadRadar()}
            disabled={loading}
          >
            Retry
          </button>
        </div>
      )}

      <div className="metrics-grid compact-metrics">
        <div className="metric-card">
          <span className="status-label">Active Emergencies</span>
          <strong className="metric-value accent-danger">
            {activeDispatches.length}
          </strong>
        </div>
        <div className="metric-card">
          <span className="status-label">On-Duty Verified Mechanics</span>
          <strong className="metric-value accent-ok">{onDutyCount}</strong>
        </div>
        <div className="metric-card">
          <span className="status-label">Mechanics On Active Job</span>
          <strong className="metric-value accent-warn">{activeJobCount}</strong>
        </div>
        <div className="metric-card">
          <span className="status-label">Total Verified Fleet</span>
          <strong className="metric-value">{mechanics.length}</strong>
        </div>
      </div>

      <div className="radar-grid">
        <div className="table-panel">
          <div className="panel-toolbar">
            <h2 className="section-heading">
              Open Emergencies ({activeDispatches.length})
            </h2>
            <Link to="/dispatches" className="text-link">
              Open Override Console →
            </Link>
          </div>
          <div className="table-scroll">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Code / Fault</th>
                  <th>Status</th>
                  <th>Location</th>
                  <th>Assigned Workshop</th>
                </tr>
              </thead>
              <tbody>
                {loading && activeDispatches.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      Loading active emergencies…
                    </td>
                  </tr>
                ) : activeDispatches.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      {errorMsg
                        ? 'Unable to load active emergencies.'
                        : 'No active roadside emergencies right now.'}
                    </td>
                  </tr>
                ) : (
                  activeDispatches.map((sr) => (
                    <tr key={sr.id}>
                      <td>
                        <div className="cell-primary">
                          <code>{sr.request_code}</code>
                          {sr.is_high_priority && (
                            <span className="inline-badge">
                              <StatusBadge label="SOS" tone="danger" />
                            </span>
                          )}
                        </div>
                        <div className="cell-sub">{sr.fault_type}</div>
                      </td>
                      <td>
                        <StatusBadge label={sr.status} />
                      </td>
                      <td>
                        <div>{sr.breakdown_address}</div>
                        {sr.latitude !== null && sr.longitude !== null && (
                          <a
                            href={`https://www.google.com/maps?q=${sr.latitude},${sr.longitude}`}
                            target="_blank"
                            rel="noreferrer"
                            className="text-link cell-sub"
                          >
                            {sr.latitude.toFixed(4)}, {sr.longitude.toFixed(4)} ↗
                          </a>
                        )}
                      </td>
                      <td>
                        {sr.workshop_name ?? (
                          <span className="cell-sub">
                            Searching ({sr.search_radius_km} km)
                          </span>
                        )}
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>

        <div className="table-panel">
          <div className="panel-toolbar">
            <h2 className="section-heading">
              Verified Workshops ({filteredMechanics.length})
            </h2>
            <div className="filter-bar inline-filter-bar">
              {(
                [
                  { value: 'all', label: 'All' },
                  { value: 'on_duty', label: 'On Duty' },
                  { value: 'active_job', label: 'Busy' },
                  { value: 'offline', label: 'Off Duty' },
                ] as const
              ).map((f) => (
                <button
                  key={f.value}
                  type="button"
                  className={`filter-chip${dutyFilter === f.value ? ' active' : ''}`}
                  onClick={() => setDutyFilter(f.value)}
                >
                  {f.label}
                </button>
              ))}
            </div>
          </div>

          <div className="table-scroll">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Workshop</th>
                  <th>Duty / Load</th>
                  <th>GPS Telemetry</th>
                  <th>Capabilities</th>
                </tr>
              </thead>
              <tbody>
                {loading && filteredMechanics.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      Loading verified workshops…
                    </td>
                  </tr>
                ) : filteredMechanics.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      <div>
                        {errorMsg
                          ? 'Unable to load verified workshops.'
                          : 'No verified workshops match this duty filter.'}
                      </div>
                      {!errorMsg && dutyFilter !== 'all' && (
                        <div className="empty-cell-actions">
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => setDutyFilter('all')}
                          >
                            Show All Workshops
                          </button>
                        </div>
                      )}
                    </td>
                  </tr>
                ) : (
                  filteredMechanics.map((m) => (
                    <tr key={m.profile_id}>
                      <td>
                        <div className="cell-primary">{m.workshop_name}</div>
                        <div className="cell-sub">
                          {m.workshop_address} • ★ {Number(m.rating).toFixed(1)}{' '}
                          ({m.total_rescues} rescues)
                        </div>
                      </td>
                      <td>
                        <div className="badge-stack">
                          <StatusBadge
                            label={m.is_on_duty ? 'on_duty' : 'off_duty'}
                            tone={m.is_on_duty ? 'ok' : 'neutral'}
                          />
                          {m.has_active_job && (
                            <StatusBadge label="active job" tone="warn" />
                          )}
                        </div>
                      </td>
                      <td>
                        {m.latitude !== null && m.longitude !== null ? (
                          <a
                            href={`https://www.google.com/maps?q=${m.latitude},${m.longitude}`}
                            target="_blank"
                            rel="noreferrer"
                            className="text-link"
                          >
                            {m.latitude.toFixed(4)}, {m.longitude.toFixed(4)} ↗
                          </a>
                        ) : (
                          <span className="cell-sub">No GPS fix</span>
                        )}
                      </td>
                      <td>
                        <div className="cell-sub">
                          {m.specializations.slice(0, 3).join(', ') || 'General'}
                        </div>
                        <div className="cell-sub">
                          {m.vehicle_specializations.join(', ') || 'All classes'}
                        </div>
                      </td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>
      </div>
    </section>
  );
}
