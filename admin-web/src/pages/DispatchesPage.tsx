import { useCallback, useEffect, useState } from 'react';
import { adminApi } from '../services/adminApi';
import {
  formatDateTime,
  PaginationBar,
  shortUuid,
  StatusBadge,
} from '../components/AdminUi';
import type {
  AdminDispatchRow,
  DispatchOverrideAction,
  DispatchStatusFilter,
} from '../types/admin';

const PAGE_SIZE = 25;

const STATUS_FILTERS: { value: DispatchStatusFilter; label: string }[] = [
  { value: '', label: 'All' },
  { value: 'active', label: 'Active Only' },
  { value: 'searching', label: 'Searching' },
  { value: 'assigned', label: 'Assigned' },
  { value: 'en_route', label: 'En Route' },
  { value: 'servicing', label: 'Servicing' },
  { value: 'completed', label: 'Completed' },
  { value: 'cancelled', label: 'Cancelled' },
];

export function DispatchesPage() {
  const [statusFilter, setStatusFilter] = useState<DispatchStatusFilter>('');
  const [page, setPage] = useState(0);
  const [rows, setRows] = useState<AdminDispatchRow[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const [overrideReason, setOverrideReason] = useState('');
  const [actionBusy, setActionBusy] = useState(false);
  const [actionNotice, setActionNotice] = useState<string | null>(null);

  const loadDispatches = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const data = await adminApi.listDispatches({
        status: statusFilter,
        limit: PAGE_SIZE,
        offset: page * PAGE_SIZE,
      });
      setRows(data);
      setSelectedId((prev) =>
        prev && data.some((d) => d.id === prev) ? prev : (data[0]?.id ?? null),
      );
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to load dispatches.',
      );
    } finally {
      setLoading(false);
    }
  }, [statusFilter, page]);

  useEffect(() => {
    void loadDispatches();
  }, [loadDispatches]);

  const selected = rows.find((d) => d.id === selectedId) ?? null;
  const isTerminal = Boolean(
    selected &&
      (selected.status === 'completed' || selected.status === 'cancelled'),
  );
  const canForceComplete = Boolean(
    selected &&
      !isTerminal &&
      selected.mechanic_id !== null &&
      selected.status !== 'created' &&
      selected.status !== 'searching',
  );

  async function handleOverride(action: DispatchOverrideAction) {
    if (!selected || actionBusy || isTerminal) return;
    if (overrideReason.trim().length < 3) {
      setErrorMsg(
        'Enter an audit reason (at least 3 characters) before executing an override.',
      );
      return;
    }
    setActionBusy(true);
    setErrorMsg(null);
    setActionNotice(null);
    try {
      await adminApi.overrideDispatch({
        requestId: selected.id,
        action,
        reason: overrideReason,
      });
      setActionNotice(
        `Executed ${action} on ${selected.request_code}. Audit record created.`,
      );
      setOverrideReason('');
      await loadDispatches();
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Administrative override failed.',
      );
    } finally {
      setActionBusy(false);
    }
  }

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <span className="mira-eyebrow">
            <span className="mira-eyebrow-dot" aria-hidden="true" />
            Dispatch control
          </span>
          <h1 className="command-title">
            Rescue dispatches.{' '}
            <span className="title-muted">Oversight &amp; overrides.</span>
          </h1>
          <p className="command-subtitle">
            Monitor roadside emergencies via <code>admin_list_dispatches</code>{' '}
            and execute audited interventions via{' '}
            <code>admin_override_service_request</code>.
          </p>
        </div>
        <button
          type="button"
          className="secondary-button compact-button"
          onClick={() => void loadDispatches()}
          disabled={loading}
        >
          {loading ? 'Refreshing…' : 'Refresh'}
        </button>
      </header>

      <div className="filter-bar">
        {STATUS_FILTERS.map((f) => (
          <button
            key={f.label}
            type="button"
            className={`filter-chip${statusFilter === f.value ? ' active' : ''}`}
            onClick={() => {
              setStatusFilter(f.value);
              setPage(0);
              setActionNotice(null);
              setErrorMsg(null);
            }}
          >
            {f.label}
          </button>
        ))}
      </div>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span>{errorMsg}</span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadDispatches()}
            disabled={loading}
          >
            Retry
          </button>
        </div>
      )}
      {actionNotice && (
        <div className="notice-banner notice-ok" role="status">
          {actionNotice}
        </div>
      )}

      <div className="split-workspace">
        <div className="table-panel">
          <div className="table-scroll">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Request / Fault</th>
                  <th>Status</th>
                  <th>Motorist</th>
                  <th>Workshop</th>
                  <th>Created</th>
                </tr>
              </thead>
              <tbody>
                {loading && rows.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      Loading dispatch records…
                    </td>
                  </tr>
                ) : rows.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      <div>
                        {errorMsg
                          ? 'Unable to load dispatch records.'
                          : 'No dispatches match this status filter.'}
                      </div>
                      <div className="empty-cell-actions">
                        {errorMsg ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => void loadDispatches()}
                            disabled={loading}
                          >
                            Retry
                          </button>
                        ) : statusFilter !== '' ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => {
                              setStatusFilter('');
                              setPage(0);
                            }}
                          >
                            Show All Dispatches
                          </button>
                        ) : null}
                      </div>
                    </td>
                  </tr>
                ) : (
                  rows.map((d) => (
                    <tr
                      key={d.id}
                      className={selectedId === d.id ? 'selected-row' : ''}
                      onClick={() => {
                        setSelectedId(d.id);
                        setActionNotice(null);
                        setErrorMsg(null);
                      }}
                    >
                      <td>
                        <div className="cell-primary">
                          <code>{d.request_code}</code>
                          {d.is_high_priority && (
                            <span className="inline-badge">
                              <StatusBadge label="SOS" tone="danger" />
                            </span>
                          )}
                        </div>
                        <div className="cell-sub">{d.fault_type}</div>
                      </td>
                      <td>
                        <StatusBadge label={d.status} />
                      </td>
                      <td>{d.motorist_name ?? shortUuid(d.motorist_id)}</td>
                      <td>
                        {d.workshop_name ?? (
                          <span className="cell-sub">Unassigned</span>
                        )}
                      </td>
                      <td>{formatDateTime(d.created_at)}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
          <PaginationBar
            page={page}
            pageSize={PAGE_SIZE}
            rowCount={rows.length}
            loading={loading}
            onPrev={() => setPage((p) => Math.max(0, p - 1))}
            onNext={() => setPage((p) => p + 1)}
          />
        </div>

        <aside className="detail-panel" aria-label="Dispatch details">
          {!selected ? (
            <p className="detail-empty">
              Select a service request to inspect location telemetry, assignment
              history, and administrative override controls.
            </p>
          ) : (
            <div className="detail-stack">
              <div className="detail-header">
                <div>
                  <h2 className="detail-title">
                    <code>{selected.request_code}</code>
                  </h2>
                  <p className="cell-sub">{selected.fault_type}</p>
                </div>
                <StatusBadge label={selected.status} />
              </div>

              <dl className="detail-dl">
                <div>
                  <dt>Request ID</dt>
                  <dd>
                    <code>{selected.id}</code>
                  </dd>
                </div>
                <div>
                  <dt>Breakdown Location</dt>
                  <dd>
                    {selected.breakdown_address}
                    {selected.latitude !== null && selected.longitude !== null && (
                      <div>
                        <a
                          href={`https://www.google.com/maps?q=${selected.latitude},${selected.longitude}`}
                          target="_blank"
                          rel="noreferrer"
                          className="text-link cell-sub"
                        >
                          {selected.latitude.toFixed(5)},{' '}
                          {selected.longitude.toFixed(5)} ↗
                        </a>
                      </div>
                    )}
                  </dd>
                </div>
                <div>
                  <dt>Search Radius</dt>
                  <dd>{selected.search_radius_km} km</dd>
                </div>
                <div>
                  <dt>Motorist</dt>
                  <dd>
                    {selected.motorist_name ?? 'Unknown'} (
                    <code>{shortUuid(selected.motorist_id)}</code>)
                  </dd>
                </div>
                <div>
                  <dt>Assigned Workshop</dt>
                  <dd>
                    {selected.workshop_name ?? 'None'}
                    {selected.mechanic_id
                      ? ` (${shortUuid(selected.mechanic_id)})`
                      : ''}
                  </dd>
                </div>
                <div>
                  <dt>Created / Assigned</dt>
                  <dd>
                    {formatDateTime(selected.created_at)} /{' '}
                    {formatDateTime(selected.assigned_at)}
                  </dd>
                </div>
                {selected.completed_at && (
                  <div>
                    <dt>Completed At</dt>
                    <dd>{formatDateTime(selected.completed_at)}</dd>
                  </div>
                )}
                {selected.cancelled_at && (
                  <div>
                    <dt>Cancelled At</dt>
                    <dd>
                      {formatDateTime(selected.cancelled_at)}
                      {selected.cancellation_reason
                        ? ` — ${selected.cancellation_reason}`
                        : ''}
                    </dd>
                  </div>
                )}
              </dl>

              <div className="detail-section">
                <h3 className="section-heading">Administrative Override</h3>
                {isTerminal ? (
                  <p className="cell-sub">
                    Terminal service requests (<code>completed</code> or{' '}
                    <code>cancelled</code>) are immutable and cannot be
                    overridden.
                  </p>
                ) : (
                  <>
                    <label className="field-label">
                      <span>Override Reason (Required for Audit Log)</span>
                      <textarea
                        rows={2}
                        value={overrideReason}
                        onChange={(e) => setOverrideReason(e.target.value)}
                        placeholder="e.g. Assigned mechanic unresponsive for >15 minutes"
                        disabled={actionBusy}
                      />
                    </label>
                    <div className="action-stack">
                      <button
                        type="button"
                        className="secondary-button compact-button"
                        disabled={actionBusy}
                        onClick={() => void handleOverride('reassign_searching')}
                      >
                        Return to Searching (Unassign Mechanic)
                      </button>
                      <button
                        type="button"
                        className="primary-button compact-button"
                        disabled={actionBusy || !canForceComplete}
                        title={
                          !canForceComplete
                            ? 'Only assigned, non-searching requests can be force-completed'
                            : undefined
                        }
                        onClick={() => void handleOverride('force_complete')}
                      >
                        Force Complete Rescue
                      </button>
                      <button
                        type="button"
                        className="danger-button compact-button"
                        disabled={actionBusy}
                        onClick={() => void handleOverride('cancel_request')}
                      >
                        Cancel Service Request
                      </button>
                    </div>
                  </>
                )}
              </div>
            </div>
          )}
        </aside>
      </div>
    </section>
  );
}
