import { useCallback, useEffect, useState } from 'react';
import { adminApi } from '../services/adminApi';
import {
  formatDateTime,
  PaginationBar,
  shortUuid,
  StatusBadge,
} from '../components/AdminUi';
import type {
  KycDocumentType,
  VerificationQueueRow,
  VerificationStatusFilter,
} from '../types/admin';

const PAGE_SIZE = 25;

const DOC_LABELS: Record<KycDocumentType, string> = {
  nid_front: 'NID Front',
  nid_back: 'NID Back',
  trade_license: 'Trade License',
};

export function KycQueuePage() {
  const [statusFilter, setStatusFilter] =
    useState<VerificationStatusFilter>('pending');
  const [page, setPage] = useState(0);
  const [rows, setRows] = useState<VerificationQueueRow[]>([]);
  const [selectedId, setSelectedId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  const [reason, setReason] = useState('');
  const [actionBusy, setActionBusy] = useState(false);
  const [actionNotice, setActionNotice] = useState<string | null>(null);

  const [previewDoc, setPreviewDoc] = useState<{
    type: KycDocumentType;
    url: string;
    expiresIn: number;
  } | null>(null);
  const [previewLoading, setPreviewLoading] = useState<KycDocumentType | null>(
    null,
  );
  const [previewError, setPreviewError] = useState<string | null>(null);

  const loadQueue = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const data = await adminApi.listVerifications({
        status: statusFilter,
        limit: PAGE_SIZE,
        offset: page * PAGE_SIZE,
      });
      setRows(data);
      setSelectedId((prev) =>
        prev && data.some((r) => r.profile_id === prev)
          ? prev
          : (data[0]?.profile_id ?? null),
      );
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to load verification queue.',
      );
    } finally {
      setLoading(false);
    }
  }, [statusFilter, page]);

  useEffect(() => {
    void loadQueue();
  }, [loadQueue]);

  const selected = rows.find((r) => r.profile_id === selectedId) ?? null;

  function handleSelect(row: VerificationQueueRow) {
    setSelectedId(row.profile_id);
    setReason('');
    setActionNotice(null);
    setPreviewDoc(null);
    setPreviewError(null);
  }

  async function handlePreviewDocument(docType: KycDocumentType) {
    if (!selected || previewLoading) return;
    setPreviewLoading(docType);
    setPreviewError(null);
    setPreviewDoc(null);
    try {
      const res = await adminApi.getKycSignedUrl({
        mechanicId: selected.profile_id,
        documentType: docType,
      });
      setPreviewDoc({
        type: docType,
        url: res.signed_url,
        expiresIn: res.expires_in_seconds,
      });
    } catch (err) {
      setPreviewError(
        err instanceof Error ? err.message : 'Could not load signed KYC document.',
      );
    } finally {
      setPreviewLoading(null);
    }
  }

  async function handleReview(approved: boolean) {
    if (!selected || actionBusy) return;
    if (reason.trim().length < 3) {
      setErrorMsg(
        'Enter an audit review reason (at least 3 characters) before approving or rejecting.',
      );
      return;
    }
    setActionBusy(true);
    setErrorMsg(null);
    setActionNotice(null);
    try {
      await adminApi.reviewVerification({
        mechanicId: selected.profile_id,
        approved,
        reason,
      });
      setActionNotice(
        approved
          ? `Approved workshop verification for ${selected.workshop_name ?? selected.full_name ?? shortUuid(selected.profile_id)}.`
          : `Rejected verification for ${selected.workshop_name ?? selected.full_name ?? shortUuid(selected.profile_id)}.`,
      );
      setReason('');
      setPreviewDoc(null);
      await loadQueue();
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to review verification.',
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
            Verification queue
          </span>
          <h1 className="command-title">
            Mechanic KYC.{' '}
            <span className="title-muted">Private document review.</span>
          </h1>
          <p className="command-subtitle">
            Inspect private NID & trade-license submissions via{' '}
            <code>admin-kyc-signed-url</code> (60s TTL, audited) and decide via{' '}
            <code>review_mechanic_verification</code>.
          </p>
        </div>
        <button
          type="button"
          className="secondary-button compact-button"
          onClick={() => void loadQueue()}
          disabled={loading}
        >
          {loading ? 'Refreshing…' : 'Refresh'}
        </button>
      </header>

      <div className="filter-bar">
        {(
          [
            { value: 'pending', label: 'Pending Review' },
            { value: 'approved', label: 'Approved' },
            { value: 'rejected', label: 'Rejected' },
            { value: '', label: 'All Submissions' },
          ] as const
        ).map((tab) => (
          <button
            key={tab.label}
            type="button"
            className={`filter-chip${statusFilter === tab.value ? ' active' : ''}`}
            onClick={() => {
              setStatusFilter(tab.value);
              setPage(0);
              setActionNotice(null);
              setErrorMsg(null);
            }}
          >
            {tab.label}
          </button>
        ))}
      </div>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span>{errorMsg}</span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadQueue()}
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
                  <th>Workshop / Mechanic</th>
                  <th>NID (Masked)</th>
                  <th>Trade License</th>
                  <th>Status</th>
                  <th>Updated</th>
                </tr>
              </thead>
              <tbody>
                {loading && rows.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      Loading KYC queue…
                    </td>
                  </tr>
                ) : rows.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      <div>
                        {errorMsg
                          ? 'Unable to load mechanic verification records.'
                          : 'No mechanic verification records match this filter.'}
                      </div>
                      <div className="empty-cell-actions">
                        {errorMsg ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => void loadQueue()}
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
                            Show All Submissions
                          </button>
                        ) : null}
                      </div>
                    </td>
                  </tr>
                ) : (
                  rows.map((row) => (
                    <tr
                      key={row.profile_id}
                      className={
                        selectedId === row.profile_id ? 'selected-row' : ''
                      }
                      onClick={() => handleSelect(row)}
                    >
                      <td>
                        <div className="cell-primary">
                          {row.workshop_name ?? 'Unnamed Workshop'}
                        </div>
                        <div className="cell-sub">
                          {row.full_name ?? shortUuid(row.profile_id)}
                        </div>
                      </td>
                      <td>
                        <code>{row.nid_number_masked ?? '—'}</code>
                      </td>
                      <td>
                        <code>{row.trade_license_number ?? '—'}</code>
                      </td>
                      <td>
                        <StatusBadge label={row.verification_status} />
                      </td>
                      <td>{formatDateTime(row.updated_at)}</td>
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

        <aside className="detail-panel" aria-label="KYC inspection panel">
          {!selected ? (
            <p className="detail-empty">
              Select a verification submission to inspect private documents and
              record an audited approval or rejection.
            </p>
          ) : (
            <div className="detail-stack">
              <div className="detail-header">
                <div>
                  <h2 className="detail-title">
                    {selected.workshop_name ?? 'Unnamed Workshop'}
                  </h2>
                  <p className="cell-sub">
                    {selected.full_name ?? 'Unknown'} •{' '}
                    <code>{selected.profile_id}</code>
                  </p>
                </div>
                <StatusBadge label={selected.verification_status} />
              </div>

              <dl className="detail-dl">
                <div>
                  <dt>Address</dt>
                  <dd>{selected.workshop_address ?? '—'}</dd>
                </div>
                <div>
                  <dt>Account Active</dt>
                  <dd>
                    <StatusBadge
                      label={selected.is_active ? 'active' : 'suspended'}
                    />
                  </dd>
                </div>
                <div>
                  <dt>Masked NID</dt>
                  <dd>
                    <code>{selected.nid_number_masked ?? 'Missing'}</code>
                  </dd>
                </div>
                <div>
                  <dt>Trade License</dt>
                  <dd>
                    <code>{selected.trade_license_number ?? 'Missing'}</code>
                  </dd>
                </div>
                <div>
                  <dt>Submitted</dt>
                  <dd>{formatDateTime(selected.submitted_at)}</dd>
                </div>
                {selected.rejection_reason && (
                  <div>
                    <dt>Last Rejection Reason</dt>
                    <dd className="text-danger">{selected.rejection_reason}</dd>
                  </div>
                )}
              </dl>

              <div className="detail-section">
                <h3 className="section-heading">
                  Private Storage Documents (Audited 60s Signed URL)
                </h3>
                <div className="doc-button-row">
                  {(['nid_front', 'nid_back', 'trade_license'] as const).map(
                    (docType) => {
                      const hasFile =
                        (docType === 'nid_front' &&
                          Boolean(selected.nid_front_url)) ||
                        (docType === 'nid_back' &&
                          Boolean(selected.nid_back_url)) ||
                        (docType === 'trade_license' &&
                          Boolean(selected.trade_license_url));
                      return (
                        <button
                          key={docType}
                          type="button"
                          className="secondary-button compact-button"
                          disabled={!hasFile || previewLoading !== null}
                          onClick={() => void handlePreviewDocument(docType)}
                        >
                          {previewLoading === docType
                            ? 'Minting…'
                            : hasFile
                              ? `View ${DOC_LABELS[docType]}`
                              : `${DOC_LABELS[docType]} Missing`}
                        </button>
                      );
                    },
                  )}
                </div>

                {previewError && (
                  <div className="notice-banner notice-warning" role="alert">
                    {previewError}
                  </div>
                )}

                {previewDoc && (
                  <div className="kyc-preview-card">
                    <div className="kyc-preview-meta">
                      <span>{DOC_LABELS[previewDoc.type]}</span>
                      <span>
                        Expires in {previewDoc.expiresIn}s • Access audited
                      </span>
                    </div>
                    <img
                      src={previewDoc.url}
                      alt={`${DOC_LABELS[previewDoc.type]} preview`}
                      className="kyc-preview-image"
                    />
                  </div>
                )}
              </div>

              <div className="detail-section">
                <h3 className="section-heading">Audited Decision</h3>
                <label className="field-label">
                  <span>Review / Rejection Reason (Required for Audit Log)</span>
                  <textarea
                    rows={3}
                    value={reason}
                    onChange={(e) => setReason(e.target.value)}
                    placeholder="e.g. Verified NID and DSCC trade license match workshop registration."
                    disabled={actionBusy}
                  />
                </label>
                <div className="action-row">
                  <button
                    type="button"
                    className="primary-button compact-button"
                    disabled={actionBusy || !selected.is_active}
                    onClick={() => void handleReview(true)}
                  >
                    {actionBusy ? 'Saving…' : 'Approve Workshop'}
                  </button>
                  <button
                    type="button"
                    className="danger-button compact-button"
                    disabled={actionBusy}
                    onClick={() => void handleReview(false)}
                  >
                    Reject Submission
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
