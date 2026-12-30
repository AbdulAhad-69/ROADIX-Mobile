import { useCallback, useEffect, useState } from 'react';
import { adminApi } from '../services/adminApi';
import {
  formatDateTime,
  PaginationBar,
  shortUuid,
  StatusBadge,
} from '../components/AdminUi';
import { downloadCsv } from '../utils/csv';
import type { AuditLogRow } from '../types/admin';

const PAGE_SIZE = 30;

const KNOWN_ACTIONS = [
  '',
  'REVIEW_MECHANIC_VERIFICATION',
  'KYC_DOCUMENT_VIEWED',
  'SUSPEND_USER',
  'REACTIVATE_USER',
  'REVOKE_USER_SESSION',
  'SET_USER_ROLE',
  'ADMIN_OVERRIDE_CANCEL_REQUEST',
  'ADMIN_OVERRIDE_FORCE_COMPLETE',
  'ADMIN_OVERRIDE_REASSIGN_SEARCHING',
  'UPSERT_RATE_CARD',
] as const;

const KNOWN_ENTITIES = [
  '',
  'profiles',
  'mechanic_profiles',
  'mechanic_verifications',
  'service_requests',
  'standard_rate_cards',
] as const;

export function AuditLogsPage() {
  const [actionFilter, setActionFilter] = useState('');
  const [entityFilter, setEntityFilter] = useState('');
  const [page, setPage] = useState(0);
  const [rows, setRows] = useState<AuditLogRow[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const loadLogs = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const data = await adminApi.listAuditLogs({
        action: actionFilter,
        targetEntity: entityFilter,
        limit: PAGE_SIZE,
        offset: page * PAGE_SIZE,
      });
      setRows(data);
      setSelectedId((prev) =>
        prev && data.some((l) => l.id === prev) ? prev : (data[0]?.id ?? null),
      );
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to load audit logs.',
      );
    } finally {
      setLoading(false);
    }
  }, [actionFilter, entityFilter, page]);

  useEffect(() => {
    void loadLogs();
  }, [loadLogs]);

  const selected = rows.find((l) => l.id === selectedId) ?? null;

  function handleExportCsv() {
    if (rows.length === 0) return;
    const actionSlug = actionFilter ? actionFilter.toLowerCase() : 'all';
    downloadCsv(
      `roadix-audit-logs-${actionSlug}-page-${page + 1}.csv`,
      [
        'id',
        'created_at',
        'action',
        'target_entity',
        'target_id',
        'admin_id',
        'admin_name',
        'payload_json',
      ],
      rows.map((log) => [
        log.id,
        log.created_at,
        log.action,
        log.target_entity,
        log.target_id ?? '',
        log.admin_id,
        log.admin_name ?? '',
        JSON.stringify(log.payload ?? {}),
      ]),
    );
  }

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <span className="mira-eyebrow">
            <span className="mira-eyebrow-dot" aria-hidden="true" />
            Compliance trail
          </span>
          <h1 className="command-title">
            Audit logs.{' '}
            <span className="title-muted">Immutable operator history.</span>
          </h1>
          <p className="command-subtitle">
            Append-only trail from <code>admin_list_audit_logs</code> recording
            every privileged mutation and private KYC document access.
          </p>
        </div>
        <div className="toolbar-actions">
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={handleExportCsv}
            disabled={loading || rows.length === 0}
            title="Export current page rows to CSV (formula-injection safe)"
          >
            Export CSV
          </button>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadLogs()}
            disabled={loading}
          >
            {loading ? 'Refreshing…' : 'Refresh'}
          </button>
        </div>
      </header>

      <div className="toolbar-row">
        <label className="inline-select-label">
          <span>Action</span>
          <select
            className="select-input"
            value={actionFilter}
            onChange={(e) => {
              setActionFilter(e.target.value);
              setPage(0);
            }}
          >
            {KNOWN_ACTIONS.map((a) => (
              <option key={a || 'all'} value={a}>
                {a || 'All Actions'}
              </option>
            ))}
          </select>
        </label>

        <label className="inline-select-label">
          <span>Target Entity</span>
          <select
            className="select-input"
            value={entityFilter}
            onChange={(e) => {
              setEntityFilter(e.target.value);
              setPage(0);
            }}
          >
            {KNOWN_ENTITIES.map((ent) => (
              <option key={ent || 'all'} value={ent}>
                {ent || 'All Entities'}
              </option>
            ))}
          </select>
        </label>
      </div>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span>{errorMsg}</span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadLogs()}
            disabled={loading}
          >
            Retry
          </button>
        </div>
      )}

      <div className="split-workspace">
        <div className="table-panel">
          <div className="table-scroll">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Timestamp</th>
                  <th>Action</th>
                  <th>Entity / Target</th>
                  <th>Administrator</th>
                </tr>
              </thead>
              <tbody>
                {loading && rows.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      Loading audit trail…
                    </td>
                  </tr>
                ) : rows.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      <div>
                        {errorMsg
                          ? 'Unable to load audit trail.'
                          : 'No audit records match these filters.'}
                      </div>
                      <div className="empty-cell-actions">
                        {errorMsg ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => void loadLogs()}
                            disabled={loading}
                          >
                            Retry
                          </button>
                        ) : actionFilter !== '' || entityFilter !== '' ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => {
                              setActionFilter('');
                              setEntityFilter('');
                              setPage(0);
                            }}
                          >
                            Clear Filters
                          </button>
                        ) : null}
                      </div>
                    </td>
                  </tr>
                ) : (
                  rows.map((log) => (
                    <tr
                      key={log.id}
                      className={selectedId === log.id ? 'selected-row' : ''}
                      onClick={() => setSelectedId(log.id)}
                    >
                      <td>{formatDateTime(log.created_at)}</td>
                      <td>
                        <StatusBadge
                          label={log.action}
                          tone={
                            log.action.includes('SUSPEND') ||
                            log.action.includes('REVOKE') ||
                            log.action.includes('CANCEL')
                              ? 'danger'
                              : log.action.includes('KYC') ||
                                  log.action.includes('VERIFICATION')
                                ? 'warn'
                                : 'info'
                          }
                        />
                      </td>
                      <td>
                        <div>
                          <code>{log.target_entity}</code>
                        </div>
                        <div className="cell-sub">
                          <code>{shortUuid(log.target_id)}</code>
                        </div>
                      </td>
                      <td>{log.admin_name ?? shortUuid(log.admin_id)}</td>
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

        <aside className="detail-panel" aria-label="Audit entry payload">
          {!selected ? (
            <p className="detail-empty">
              Select an audit log entry to inspect its full structured JSON
              payload.
            </p>
          ) : (
            <div className="detail-stack">
              <div className="detail-header">
                <div>
                  <h2 className="detail-title">{selected.action}</h2>
                  <p className="cell-sub">
                    {formatDateTime(selected.created_at)}
                  </p>
                </div>
              </div>

              <dl className="detail-dl">
                <div>
                  <dt>Audit ID</dt>
                  <dd>
                    <code>{selected.id}</code>
                  </dd>
                </div>
                <div>
                  <dt>Admin Actor</dt>
                  <dd>
                    {selected.admin_name ?? 'Unknown'} (
                    <code>{selected.admin_id}</code>)
                  </dd>
                </div>
                <div>
                  <dt>Target Entity</dt>
                  <dd>
                    <code>{selected.target_entity}</code>
                  </dd>
                </div>
                <div>
                  <dt>Target ID</dt>
                  <dd>
                    <code>{selected.target_id ?? '—'}</code>
                  </dd>
                </div>
              </dl>

              <div className="detail-section">
                <h3 className="section-heading">JSON Payload</h3>
                <pre className="json-pre">
                  {JSON.stringify(selected.payload ?? {}, null, 2)}
                </pre>
              </div>
            </div>
          )}
        </aside>
      </div>
    </section>
  );
}
