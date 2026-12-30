import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { useAdminAuth } from '../auth/AdminAuthContext';
import { adminApi } from '../services/adminApi';
import {
  formatDateTime,
  PaginationBar,
  shortUuid,
  StatusBadge,
} from '../components/AdminUi';
import type { AdminUserRow, UserRoleFilter } from '../types/admin';

const PAGE_SIZE = 25;

export function UsersPage() {
  const { accountContext } = useAdminAuth();
  const [roleFilter, setRoleFilter] = useState<UserRoleFilter>('');
  const [activeFilter, setActiveFilter] = useState<'all' | 'active' | 'suspended'>(
    'all',
  );
  const [searchInput, setSearchInput] = useState('');
  const [appliedSearch, setAppliedSearch] = useState('');
  const [page, setPage] = useState(0);

  const [rows, setRows] = useState<AdminUserRow[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const [auditReason, setAuditReason] = useState('');
  const [nextRole, setNextRole] = useState<'motorist' | 'mechanic' | 'admin'>(
    'motorist',
  );
  const [actionBusy, setActionBusy] = useState(false);
  const [actionNotice, setActionNotice] = useState<string | null>(null);

  const loadUsers = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const isActive =
        activeFilter === 'active'
          ? true
          : activeFilter === 'suspended'
            ? false
            : null;
      const data = await adminApi.listUsers({
        role: roleFilter,
        isActive,
        search: appliedSearch,
        limit: PAGE_SIZE,
        offset: page * PAGE_SIZE,
      });
      setRows(data);
      setSelectedId((prev) =>
        prev && data.some((u) => u.id === prev) ? prev : (data[0]?.id ?? null),
      );
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : 'Failed to load users.');
    } finally {
      setLoading(false);
    }
  }, [roleFilter, activeFilter, appliedSearch, page]);

  useEffect(() => {
    void loadUsers();
  }, [loadUsers]);

  const selected = rows.find((u) => u.id === selectedId) ?? null;

  useEffect(() => {
    if (selected) {
      setNextRole(selected.role);
    }
  }, [selected]);

  function handleSearchSubmit(e: FormEvent) {
    e.preventDefault();
    setPage(0);
    setAppliedSearch(searchInput.trim());
  }

  async function handleToggleActive(targetActive: boolean) {
    if (!selected || actionBusy) return;
    if (auditReason.trim().length < 3) {
      setErrorMsg(
        'Enter an audit reason (at least 3 characters) before changing account status.',
      );
      return;
    }
    setActionBusy(true);
    setErrorMsg(null);
    setActionNotice(null);
    try {
      await adminApi.setUserActive({
        targetUserId: selected.id,
        isActive: targetActive,
        reason: auditReason,
      });
      setActionNotice(
        targetActive
          ? `Reactivated ${selected.full_name ?? shortUuid(selected.id)}.`
          : `Suspended ${selected.full_name ?? shortUuid(selected.id)} and revoked active sessions.`,
      );
      setAuditReason('');
      await loadUsers();
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to update account status.',
      );
    } finally {
      setActionBusy(false);
    }
  }

  async function handleRevokeSessions() {
    if (!selected || actionBusy) return;
    if (auditReason.trim().length < 3) {
      setErrorMsg(
        'Enter an audit reason (at least 3 characters) before revoking sessions.',
      );
      return;
    }
    setActionBusy(true);
    setErrorMsg(null);
    setActionNotice(null);
    try {
      const res = await adminApi.revokeUserSessions({
        targetUserId: selected.id,
        reason: auditReason,
      });
      setActionNotice(
        `Revoked sessions for ${selected.full_name ?? shortUuid(selected.id)} (${res.sessions_deleted} sessions, ${res.refresh_tokens_deleted} refresh tokens deleted).`,
      );
      setAuditReason('');
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to revoke sessions.',
      );
    } finally {
      setActionBusy(false);
    }
  }

  async function handleRoleChange() {
    if (!selected || actionBusy || nextRole === selected.role) return;
    setActionBusy(true);
    setErrorMsg(null);
    setActionNotice(null);
    try {
      await adminApi.setUserRole({
        targetUserId: selected.id,
        newRole: nextRole,
      });
      setActionNotice(
        `Changed role for ${selected.full_name ?? shortUuid(selected.id)} to ${nextRole} and invalidated active sessions.`,
      );
      await loadUsers();
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to change user role.',
      );
    } finally {
      setActionBusy(false);
    }
  }

  const isSelf = Boolean(selected && selected.id === accountContext?.user_id);

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <span className="mira-eyebrow">
            <span className="mira-eyebrow-dot" aria-hidden="true" />
            Identity governance
          </span>
          <h1 className="command-title">
            Account roster.{' '}
            <span className="title-muted">Roles &amp; active sessions.</span>
          </h1>
          <p className="command-subtitle">
            Manage canonical roles (<code>set_user_role</code>), suspension (
            <code>admin_set_user_active</code>), and immediate session revocation
            (<code>admin-revoke-session</code>).
          </p>
        </div>
        <button
          type="button"
          className="secondary-button compact-button"
          onClick={() => void loadUsers()}
          disabled={loading}
        >
          {loading ? 'Refreshing…' : 'Refresh'}
        </button>
      </header>

      <div className="toolbar-row">
        <form className="search-form" onSubmit={handleSearchSubmit}>
          <input
            type="search"
            value={searchInput}
            onChange={(e) => setSearchInput(e.target.value)}
            placeholder="Search name, email, phone, or workshop…"
            aria-label="Search users"
          />
          <button type="submit" className="secondary-button compact-button">
            Search
          </button>
          {(searchInput || appliedSearch) && (
            <button
              type="button"
              className="secondary-button compact-button"
              onClick={() => {
                setSearchInput('');
                setAppliedSearch('');
                setPage(0);
              }}
            >
              Clear
            </button>
          )}
        </form>

        <div className="filter-bar inline-filter-bar">
          {(
            [
              { value: '', label: 'All Roles' },
              { value: 'motorist', label: 'Motorists' },
              { value: 'mechanic', label: 'Mechanics' },
              { value: 'admin', label: 'Admins' },
            ] as const
          ).map((r) => (
            <button
              key={r.label}
              type="button"
              className={`filter-chip${roleFilter === r.value ? ' active' : ''}`}
              onClick={() => {
                setRoleFilter(r.value);
                setPage(0);
              }}
            >
              {r.label}
            </button>
          ))}
        </div>

        <div className="filter-bar inline-filter-bar">
          {(
            [
              { value: 'all', label: 'All Status' },
              { value: 'active', label: 'Active' },
              { value: 'suspended', label: 'Suspended' },
            ] as const
          ).map((s) => (
            <button
              key={s.value}
              type="button"
              className={`filter-chip${activeFilter === s.value ? ' active' : ''}`}
              onClick={() => {
                setActiveFilter(s.value);
                setPage(0);
              }}
            >
              {s.label}
            </button>
          ))}
        </div>
      </div>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span>{errorMsg}</span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadUsers()}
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
                  <th>User / Workshop</th>
                  <th>Role</th>
                  <th>Status</th>
                  <th>Created</th>
                </tr>
              </thead>
              <tbody>
                {loading && rows.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      Loading accounts…
                    </td>
                  </tr>
                ) : rows.length === 0 ? (
                  <tr>
                    <td colSpan={4} className="empty-cell">
                      <div>
                        {errorMsg
                          ? 'Unable to load accounts.'
                          : 'No users match the current search or filters.'}
                      </div>
                      <div className="empty-cell-actions">
                        {errorMsg ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => void loadUsers()}
                            disabled={loading}
                          >
                            Retry
                          </button>
                        ) : roleFilter !== '' ||
                          activeFilter !== 'all' ||
                          appliedSearch !== '' ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => {
                              setRoleFilter('');
                              setActiveFilter('all');
                              setSearchInput('');
                              setAppliedSearch('');
                              setPage(0);
                            }}
                          >
                            Reset Filters
                          </button>
                        ) : null}
                      </div>
                    </td>
                  </tr>
                ) : (
                  rows.map((u) => (
                    <tr
                      key={u.id}
                      className={selectedId === u.id ? 'selected-row' : ''}
                      onClick={() => {
                        setSelectedId(u.id);
                        setActionNotice(null);
                        setErrorMsg(null);
                      }}
                    >
                      <td>
                        <div className="cell-primary">
                          {u.full_name ?? 'Unnamed User'}
                          {u.is_anonymous && (
                            <span className="inline-badge">
                              <StatusBadge label="guest" tone="neutral" />
                            </span>
                          )}
                        </div>
                        <div className="cell-sub">
                          {u.email ?? u.phone ?? shortUuid(u.id)}
                          {u.workshop_name ? ` • ${u.workshop_name}` : ''}
                        </div>
                      </td>
                      <td>
                        <StatusBadge label={u.role} />
                      </td>
                      <td>
                        <StatusBadge
                          label={u.is_active ? 'active' : 'suspended'}
                        />
                      </td>
                      <td>{formatDateTime(u.created_at)}</td>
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

        <aside className="detail-panel" aria-label="User controls">
          {!selected ? (
            <p className="detail-empty">
              Select an account to view profile details, suspend/reactivate,
              revoke live sessions, or perform an audited role change.
            </p>
          ) : (
            <div className="detail-stack">
              <div className="detail-header">
                <div>
                  <h2 className="detail-title">
                    {selected.full_name ?? 'Unnamed User'}
                  </h2>
                  <p className="cell-sub">
                    <code>{selected.id}</code>
                  </p>
                </div>
                <StatusBadge
                  label={selected.is_active ? 'active' : 'suspended'}
                />
              </div>

              <dl className="detail-dl">
                <div>
                  <dt>Email</dt>
                  <dd>{selected.email ?? '—'}</dd>
                </div>
                <div>
                  <dt>Phone</dt>
                  <dd>{selected.phone ?? '—'}</dd>
                </div>
                <div>
                  <dt>Canonical Role</dt>
                  <dd>
                    <StatusBadge label={selected.role} />
                  </dd>
                </div>
                <div>
                  <dt>Account Type</dt>
                  <dd>
                    {selected.is_anonymous ? 'Anonymous Guest' : 'Registered'}
                  </dd>
                </div>
                {selected.workshop_name && (
                  <div>
                    <dt>Workshop</dt>
                    <dd>
                      {selected.workshop_name} (
                      {selected.mechanic_verified ? 'Verified' : 'Unverified'})
                    </dd>
                  </div>
                )}
              </dl>

              <div className="detail-section">
                <h3 className="section-heading">
                  Suspension & Forced Session Revocation
                </h3>
                <label className="field-label">
                  <span>Audit Reason (Required)</span>
                  <textarea
                    rows={2}
                    value={auditReason}
                    onChange={(e) => setAuditReason(e.target.value)}
                    placeholder="e.g. Compromised credentials or policy violation"
                    disabled={actionBusy}
                  />
                </label>

                <div className="action-row">
                  {selected.is_active ? (
                    <button
                      type="button"
                      className="danger-button compact-button"
                      disabled={actionBusy || isSelf}
                      title={
                        isSelf
                          ? 'Administrators cannot suspend their own account'
                          : undefined
                      }
                      onClick={() => void handleToggleActive(false)}
                    >
                      Suspend Account
                    </button>
                  ) : (
                    <button
                      type="button"
                      className="primary-button compact-button"
                      disabled={actionBusy}
                      onClick={() => void handleToggleActive(true)}
                    >
                      Reactivate Account
                    </button>
                  )}

                  <button
                    type="button"
                    className="secondary-button compact-button"
                    disabled={actionBusy}
                    onClick={() => void handleRevokeSessions()}
                  >
                    Revoke Live Sessions
                  </button>
                </div>
              </div>

              <div className="detail-section">
                <h3 className="section-heading">Controlled Role Assignment</h3>
                <p className="cell-sub">
                  One role per account. Changing roles immediately revokes
                  target sessions and writes an audit record.
                </p>
                <div className="action-row">
                  <select
                    className="select-input"
                    aria-label="Target role"
                    value={nextRole}
                    disabled={actionBusy || selected.is_anonymous}
                    onChange={(e) =>
                      setNextRole(
                        e.target.value as 'motorist' | 'mechanic' | 'admin',
                      )
                    }
                  >
                    <option value="motorist">motorist</option>
                    <option value="mechanic">mechanic</option>
                    <option value="admin">admin</option>
                  </select>
                  <button
                    type="button"
                    className="secondary-button compact-button"
                    disabled={
                      actionBusy ||
                      selected.is_anonymous ||
                      nextRole === selected.role
                    }
                    onClick={() => void handleRoleChange()}
                  >
                    Apply Role
                  </button>
                </div>
              </div>
            </div>
          )}
        </aside>
      </div>
    </section>
  );
}
