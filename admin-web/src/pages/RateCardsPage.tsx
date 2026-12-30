import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { adminApi } from '../services/adminApi';
import { formatBdt, formatDateTime, StatusBadge } from '../components/AdminUi';
import type { RateCardRow, VehicleClass } from '../types/admin';

const VEHICLE_CLASSES: VehicleClass[] = [
  'Passenger Car',
  'Motorcycle',
  'Light Commercial',
];

export function RateCardsPage() {
  const [rows, setRows] = useState<RateCardRow[]>([]);
  const [vehicleFilter, setVehicleFilter] = useState<'' | VehicleClass>('');
  const [loading, setLoading] = useState(true);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const [faultType, setFaultType] = useState('');
  const [vehicleType, setVehicleType] = useState<VehicleClass>('Passenger Car');
  const [baseFee, setBaseFee] = useState('');
  const [maxFee, setMaxFee] = useState('');
  const [currency, setCurrency] = useState('BDT');
  const [reason, setReason] = useState('');
  const [saving, setSaving] = useState(false);

  const loadCards = useCallback(async () => {
    setLoading(true);
    setErrorMsg(null);
    try {
      const data = await adminApi.listRateCards();
      setRows(data);
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to load rate cards.',
      );
    } finally {
      setLoading(false);
    }
  }, []);

  useEffect(() => {
    void loadCards();
  }, [loadCards]);

  const filtered = vehicleFilter
    ? rows.filter((r) => r.vehicle_type === vehicleFilter)
    : rows;

  function loadIntoEditor(card: RateCardRow) {
    setFaultType(card.fault_type);
    setVehicleType(card.vehicle_type);
    setBaseFee(String(card.base_diagnostic_fee));
    setMaxFee(String(card.max_diagnostic_fee));
    setCurrency(card.currency || 'BDT');
    setReason('');
    setSuccessMsg(null);
    setErrorMsg(null);
  }

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (saving) return;

    const parsedBase = Number(baseFee);
    const parsedMax = Number(maxFee);

    if (faultType.trim().length < 2) {
      setErrorMsg('Fault type must be at least 2 characters.');
      return;
    }
    if (!Number.isFinite(parsedBase) || parsedBase < 0) {
      setErrorMsg('Base diagnostic fee must be a valid non-negative number.');
      return;
    }
    if (!Number.isFinite(parsedMax) || parsedMax < parsedBase) {
      setErrorMsg(
        'Max diagnostic fee must be greater than or equal to base fee.',
      );
      return;
    }
    if (reason.trim().length < 3) {
      setErrorMsg('Provide an audit reason (at least 3 characters).');
      return;
    }

    setSaving(true);
    setErrorMsg(null);
    setSuccessMsg(null);
    try {
      await adminApi.upsertRateCard({
        faultType,
        vehicleType,
        baseFee: parsedBase,
        maxFee: parsedMax,
        currency,
        reason,
      });
      setSuccessMsg(
        `Saved rate card for ${faultType.trim()} (${vehicleType}) and recorded UPSERT_RATE_CARD audit log.`,
      );
      setReason('');
      await loadCards();
    } catch (err) {
      setErrorMsg(
        err instanceof Error ? err.message : 'Failed to save rate card.',
      );
    } finally {
      setSaving(false);
    }
  }

  return (
    <section className="admin-module-section">
      <header className="admin-module-header">
        <div>
          <span className="mira-eyebrow">
            <span className="mira-eyebrow-dot" aria-hidden="true" />
            Pricing governance
          </span>
          <h1 className="command-title">
            Diagnostic rates.{' '}
            <span className="title-muted">Standardized fee bands.</span>
          </h1>
          <p className="command-subtitle">
            Manage standardized diagnostic fee ranges via{' '}
            <code>admin_upsert_rate_card</code>. Click any row to edit its
            thresholds.
          </p>
        </div>
        <button
          type="button"
          className="secondary-button compact-button"
          onClick={() => void loadCards()}
          disabled={loading}
        >
          {loading ? 'Refreshing…' : 'Refresh'}
        </button>
      </header>

      <div className="filter-bar">
        <button
          type="button"
          className={`filter-chip${vehicleFilter === '' ? ' active' : ''}`}
          onClick={() => setVehicleFilter('')}
        >
          All Vehicle Classes ({rows.length})
        </button>
        {VEHICLE_CLASSES.map((vc) => (
          <button
            key={vc}
            type="button"
            className={`filter-chip${vehicleFilter === vc ? ' active' : ''}`}
            onClick={() => setVehicleFilter(vc)}
          >
            {vc}
          </button>
        ))}
      </div>

      {errorMsg && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span>{errorMsg}</span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => void loadCards()}
            disabled={loading}
          >
            Retry
          </button>
        </div>
      )}
      {successMsg && (
        <div className="notice-banner notice-ok" role="status">
          {successMsg}
        </div>
      )}

      <div className="split-workspace">
        <div className="table-panel">
          <div className="table-scroll">
            <table className="data-table">
              <thead>
                <tr>
                  <th>Fault Type</th>
                  <th>Vehicle Class</th>
                  <th>Base Fee</th>
                  <th>Max Fee</th>
                  <th>Created</th>
                </tr>
              </thead>
              <tbody>
                {loading && filtered.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      Loading standard rate cards…
                    </td>
                  </tr>
                ) : filtered.length === 0 ? (
                  <tr>
                    <td colSpan={5} className="empty-cell">
                      <div>
                        {errorMsg
                          ? 'Unable to load standard rate cards.'
                          : 'No rate cards found for this vehicle class.'}
                      </div>
                      <div className="empty-cell-actions">
                        {errorMsg ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => void loadCards()}
                            disabled={loading}
                          >
                            Retry
                          </button>
                        ) : vehicleFilter !== '' ? (
                          <button
                            type="button"
                            className="secondary-button compact-button"
                            onClick={() => setVehicleFilter('')}
                          >
                            Show All Classes
                          </button>
                        ) : null}
                      </div>
                    </td>
                  </tr>
                ) : (
                  filtered.map((card) => (
                    <tr
                      key={card.id}
                      onClick={() => loadIntoEditor(card)}
                      className={
                        faultType === card.fault_type &&
                        vehicleType === card.vehicle_type
                          ? 'selected-row'
                          : ''
                      }
                    >
                      <td className="cell-primary">{card.fault_type}</td>
                      <td>
                        <StatusBadge label={card.vehicle_type} tone="info" />
                      </td>
                      <td>{formatBdt(card.base_diagnostic_fee)}</td>
                      <td>{formatBdt(card.max_diagnostic_fee)}</td>
                      <td>{formatDateTime(card.created_at)}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
        </div>

        <aside className="detail-panel" aria-label="Rate card editor">
          <h2 className="detail-title">Create or Update Rate Card</h2>
          <p className="cell-sub">
            Matches on <code>(fault_type, vehicle_type)</code>. Every change is
            audited in <code>admin_audit_logs</code>.
          </p>

          <form className="command-form" onSubmit={handleSubmit} noValidate>
            <label className="field-label">
              <span>Fault Type</span>
              <input
                type="text"
                value={faultType}
                onChange={(e) => setFaultType(e.target.value)}
                placeholder="e.g. Battery Jumpstart"
                required
                disabled={saving}
              />
            </label>

            <label className="field-label">
              <span>Vehicle Class</span>
              <select
                className="select-input"
                value={vehicleType}
                onChange={(e) => setVehicleType(e.target.value as VehicleClass)}
                disabled={saving}
              >
                {VEHICLE_CLASSES.map((vc) => (
                  <option key={vc} value={vc}>
                    {vc}
                  </option>
                ))}
              </select>
            </label>

            <div className="two-col-inputs">
              <label className="field-label">
                <span>Base Fee ({currency})</span>
                <input
                  type="number"
                  min={0}
                  step="10"
                  value={baseFee}
                  onChange={(e) => setBaseFee(e.target.value)}
                  placeholder="400"
                  required
                  disabled={saving}
                />
              </label>

              <label className="field-label">
                <span>Max Fee ({currency})</span>
                <input
                  type="number"
                  min={0}
                  step="10"
                  value={maxFee}
                  onChange={(e) => setMaxFee(e.target.value)}
                  placeholder="800"
                  required
                  disabled={saving}
                />
              </label>
            </div>

            <label className="field-label">
              <span>Currency</span>
              <input
                type="text"
                maxLength={6}
                value={currency}
                onChange={(e) => setCurrency(e.target.value.toUpperCase())}
                disabled={saving}
              />
            </label>

            <label className="field-label">
              <span>Audit Reason (Required)</span>
              <textarea
                rows={2}
                value={reason}
                onChange={(e) => setReason(e.target.value)}
                placeholder="e.g. Q4 Dhaka metro pricing revision"
                required
                disabled={saving}
              />
            </label>

            <div className="action-row">
              <button
                type="submit"
                className="primary-button compact-button"
                disabled={saving}
              >
                {saving ? 'Saving Rate Card…' : 'Upsert Rate Card'}
              </button>
              <button
                type="button"
                className="secondary-button compact-button"
                disabled={saving}
                onClick={() => {
                  setFaultType('');
                  setBaseFee('');
                  setMaxFee('');
                  setCurrency('BDT');
                  setReason('');
                  setErrorMsg(null);
                  setSuccessMsg(null);
                }}
              >
                Clear
              </button>
            </div>

            <p className="form-footnote">
              Rate card deletion is intentionally omitted because no audited
              delete RPC exists in the Phase 2 backend.
            </p>
          </form>
        </aside>
      </div>
    </section>
  );
}
