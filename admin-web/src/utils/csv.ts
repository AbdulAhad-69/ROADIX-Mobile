const FORMULA_PREFIX_RE = /^[=+\-@\t\r]/;
const LEADING_WS_FORMULA_RE = /^\s+[=+\-@]/;

/**
 * Neutralize spreadsheet formula injection (OWASP CSV Injection) by prefixing
 * values starting with =, +, -, @, tab, or CR (or whitespace followed by a
 * formula trigger) with a single quote.
 */
export function neutralizeCsvFormula(value: string): string {
  if (FORMULA_PREFIX_RE.test(value) || LEADING_WS_FORMULA_RE.test(value)) {
    return `'${value}`;
  }
  return value;
}

/**
 * Format a single CSV cell per RFC-4180 with formula-injection neutralization.
 */
export function escapeCsvCell(value: unknown): string {
  if (value === null || value === undefined) return '';
  const raw =
    typeof value === 'string'
      ? value
      : typeof value === 'object'
        ? JSON.stringify(value)
        : String(value);
  const safe = neutralizeCsvFormula(raw);
  if (/[",\r\n]/.test(safe)) {
    return `"${safe.replace(/"/g, '""')}"`;
  }
  return safe;
}

/**
 * Build an RFC-4180 CRLF-delimited CSV string from headers and row tuples.
 */
export function buildCsv(
  headers: readonly string[],
  rows: readonly (readonly unknown[])[],
): string {
  const lines = [
    headers.map(escapeCsvCell).join(','),
    ...rows.map((row) => row.map(escapeCsvCell).join(',')),
  ];
  return `${lines.join('\r\n')}\r\n`;
}

/**
 * Trigger a safe client-side UTF-8 CSV download from already-loaded rows.
 */
export function downloadCsv(
  filename: string,
  headers: readonly string[],
  rows: readonly (readonly unknown[])[],
): void {
  const csvContent = buildCsv(headers, rows);
  const blob = new Blob([csvContent], { type: 'text/csv;charset=utf-8;' });
  const url = URL.createObjectURL(blob);
  const link = document.createElement('a');
  link.href = url;
  link.download = filename;
  link.rel = 'noopener';
  document.body.appendChild(link);
  link.click();
  document.body.removeChild(link);
  URL.revokeObjectURL(url);
}
