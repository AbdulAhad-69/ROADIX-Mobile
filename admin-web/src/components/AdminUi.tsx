export function formatDateTime(iso: string | null | undefined): string {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return iso;
  return d.toLocaleString(undefined, {
    year: 'numeric',
    month: 'short',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  });
}

export function formatBdt(amount: number | string | null | undefined): string {
  const num = Number(amount ?? 0);
  if (!Number.isFinite(num)) return '৳0';
  return `৳${num.toLocaleString('en-US', {
    minimumFractionDigits: 0,
    maximumFractionDigits: 2,
  })}`;
}

export function shortUuid(id: string | null | undefined): string {
  if (!id) return '—';
  return id.length > 8 ? `${id.slice(0, 8)}…` : id;
}

export type BadgeTone = 'ok' | 'warn' | 'danger' | 'info' | 'neutral';

export function statusTone(status: string | null | undefined): BadgeTone {
  switch ((status ?? '').toLowerCase()) {
    case 'approved':
    case 'completed':
    case 'active':
    case 'on_duty':
    case 'verified':
      return 'ok';
    case 'pending':
    case 'searching':
    case 'assigned':
    case 'en_route':
    case 'arrived':
    case 'diagnosing':
    case 'quote_pending':
    case 'servicing':
      return 'warn';
    case 'rejected':
    case 'cancelled':
    case 'failed':
    case 'suspended':
    case 'high_priority':
      return 'danger';
    case 'admin':
    case 'mechanic':
    case 'refunded':
      return 'info';
    default:
      return 'neutral';
  }
}

export function StatusBadge({
  label,
  tone,
}: {
  label: string;
  tone?: BadgeTone;
}) {
  const resolved = tone ?? statusTone(label);
  return <span className={`pill-badge pill-${resolved}`}>{label}</span>;
}

export function PaginationBar({
  page,
  pageSize,
  rowCount,
  loading,
  onPrev,
  onNext,
}: {
  page: number;
  pageSize: number;
  rowCount: number;
  loading: boolean;
  onPrev: () => void;
  onNext: () => void;
}) {
  const hasPrev = page > 0;
  const hasNext = rowCount >= pageSize;
  return (
    <div className="pagination-bar">
      <span className="pagination-meta">
        Page {page + 1} • Showing {rowCount} record{rowCount === 1 ? '' : 's'}
      </span>
      <div className="pagination-actions">
        <button
          type="button"
          className="secondary-button compact-button"
          disabled={!hasPrev || loading}
          onClick={onPrev}
        >
          Previous
        </button>
        <button
          type="button"
          className="secondary-button compact-button"
          disabled={!hasNext || loading}
          onClick={onNext}
        >
          Next
        </button>
      </div>
    </div>
  );
}
