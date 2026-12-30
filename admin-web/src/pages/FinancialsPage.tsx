import { useCallback, useEffect, useState } from 'react';
import { adminApi } from '../services/adminApi';
import {
  formatBdt,
  formatDateTime,
  PaginationBar,
  shortUuid,
  StatusBadge,
} from '../components/AdminUi';
import { downloadCsv } from '../utils/csv';
import type {
  AdminTransactionRow,
  TransactionStatusFilter,
} from '../types/admin';

const PAGE_SIZE = 25;

export function FinancialsPage() {
  const [statusFilter, setStatusFilter] = useState<TransactionStatusFilter>('');
  const [page, setPage] = useState(0);
  const [rows, setRows] = useState<AdminTransactionRow[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const loadTransactions = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const data = await adminApi.listTransactions({
        status: statusFilter,
        limit: PAGE_SIZE,
        offset: page * PAGE_SIZE,
      });
      setRows(data);
      setSelectedId((prev) =>
        prev && data.some((t) => t.id === prev) ? prev : (data[0]?.id ?? null),
      );
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to load transactions.',
      );
    } finally {
      setLoading(false);
    }
  }, [statusFilter, page]);

  useEffect(() => {
    void loadTransactions();
  }, [loadTransactions]);

  const selected = rows.find((t) => t.id === selectedId) ?? null;

  const pageCompletedTotal = rows
    .filter((r) => r.status === 'completed')
    .reduce((sum, r) => sum + Number(r.amount ?? 0), 0);
  const pagePendingTotal = rows
    .filter((r) => r.status === 'pending')
    .reduce((sum, r) => sum + Number(r.amount ?? 0), 0);
  const pageFailedCount = rows.filter(
    (r) => r.status === 'failed' || r.status === 'refunded',
  ).length;

  function handleExportCsv() {
    if (rows.length === 0) return;
    const statusSlug = statusFilter || 'all';
    downloadCsv(
      `roadix-transactions-${statusSlug}-page-${page + 1}.csv`,
      [
        'id',
        'request_id',
        'request_code',
        'quotation_id',
        'amount_bdt',
        'payment_method',
        'status',
        'gateway_transaction_id',
        'motorist_id',
        'mechanic_id',
        'workshop_name',
        'created_at',
      ],
      rows.map((tx) => [
        tx.id,
        tx.request_id,
        tx.request_code ?? '',
        tx.quotation_id ?? '',
        tx.amount,
        tx.payment_method,
        tx.status,
        tx.gateway_transaction_id ?? '',
        tx.motorist_id ?? '',
        tx.mechanic_id ?? '',
        tx.workshop_name ?? '',
        tx.created_at,
      ]),
    );
  }

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <span className="mira-eyebrow">
            <span className="mira-eyebrow-dot ok" aria-hidden="true" />
            Settlement ledger
          </span>
          <h1 className="command-title">
            Financials.{' '}
            <span className="title-muted">aamarPay &amp; cash settlements.</span>
          </h1>
          <p className="command-subtitle">
            Audited payment records from <code>admin_list_transactions</code>{' '}
            (aamarPay online settlements and verified cash collections).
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
            onClick={() => void loadTransactions()}
            disabled={loading}
          >
            {loading ? 'Refreshing…' : 'Refresh'}
          </button>
        </div>
      </header>

      <div className="metrics-grid compact-metrics">
        <div className="metric-card">
          <span className="status-label">Completed (Current Page)</span>
          <strong className="metric-value accent-ok">
            {formatBdt(pageCompletedTotal)}
          </strong>
        </div>
        <div className="metric-card">
          <span className="status-label">Pending (Current Page)</span>
          <strong className="metric-value accent-warn">
            {formatBdt(pagePendingTotal)}
          </strong>
        </div>
        <div className="metric-card">
          <span className="status-label">Failed / Refunded (Page)</span>
          <strong className="metric-value accent-danger">
            {pageFailedCount}
          </strong>
        </div>
      </div>

      <div className="filter-bar">
        {(
          [
            { value: '', label: 'All Transactions' },
            { value: 'completed', label: 'Completed' },
            { value: 'pending', label: 'Pending' },
            { value: 'failed', label: 'Failed' },
            { value: 'refunded', label: 'Refunded' },
          ] as const
        ).map((f) => (
          <button
            key={f.label}
            type="button"
            className={`filter-chip${statusFilter === f.value ? ' active' : ''}`}
            onClick={() => {
              setStatusFilter(f.value);
              setPage(0);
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
            onClick={() => void loadTransactions()}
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
                  <th>Request / Gateway Ref</th>
                  <th>Amount</th>
                  <th>Method</th>
                  <th>Status</th>
                  <th>Created</th>
                </tr>
              </thead>
              <tbody>
                {loading && rows.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      Loading settlement ledger…
                    </td>
                  </tr>
                ) : rows.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      <div>
                        {errorMsg
                          ? 'Unable to load settlement ledger.'
                          : 'No transactions match this filter.'}
                      </div>
                      <div className="empty-cell-actions">
                        {errorMsg ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => void loadTransactions()}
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
                            Show All Transactions
                          </button>
                        ) : null}
                      </div>
                    </td>
                  </tr>
                ) : (
                  rows.map((tx) => (
                    <tr
                      key={tx.id}
                      className={selectedId === tx.id ? 'selected-row' : ''}
                      onClick={() => setSelectedId(tx.id)}
                    >
                      <td>
                        <div className="cell-primary">
                          <code>
                            {tx.request_code ?? shortUuid(tx.request_id)}
                          </code>
                        </div>
                        <div className="cell-sub">
                          {tx.gateway_transaction_id ?? shortUuid(tx.id)}
                        </div>
                      </td>
                      <td>
                        <strong>{formatBdt(tx.amount)}</strong>
                      </td>
                      <td>{tx.payment_method}</td>
                      <td>
                        <StatusBadge label={tx.status} />
                      </td>
                      <td>{formatDateTime(tx.created_at)}</td>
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

        <aside className="detail-panel" aria-label="Transaction details">
          {!selected ? (
            <p className="detail-empty">
              Select a transaction to inspect gateway metadata, quotation link,
              and workshop settlement details.
            </p>
          ) : (
            <div className="detail-stack">
              <div className="detail-header">
                <div>
                  <h2 className="detail-title">{formatBdt(selected.amount)}</h2>
                  <p className="cell-sub">{selected.payment_method}</p>
                </div>
                <StatusBadge label={selected.status} />
              </div>

              <dl className="detail-dl">
                <div>
                  <dt>Transaction ID</dt>
                  <dd>
                    <code>{selected.id}</code>
                  </dd>
                </div>
                <div>
                  <dt>Gateway Reference</dt>
                  <dd>
                    <code>{selected.gateway_transaction_id ?? 'Cash / None'}</code>
                  </dd>
                </div>
                <div>
                  <dt>Service Request</dt>
                  <dd>
                    <code>{selected.request_code ?? selected.request_id}</code>
                  </dd>
                </div>
                <div>
                  <dt>Quotation ID</dt>
                  <dd>
                    <code>{selected.quotation_id ?? '—'}</code>
                  </dd>
                </div>
                <div>
                  <dt>Workshop</dt>
                  <dd>{selected.workshop_name ?? '—'}</dd>
                </div>
                <div>
                  <dt>Recorded At</dt>
                  <dd>{formatDateTime(selected.created_at)}</dd>
                </div>
              </dl>

              <div className="notice-banner notice-info">
                Read-only ledger view: refund and mechanic payout settlement
                mutations require dedicated audited backend RPCs / gateway
                refund Edge Functions (not yet provisioned in Phase 2).
              </div>
            </div>
          )}
        </aside>
      </div>
    </section>
  );
}
