import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import {
  buildCsv,
  escapeCsvCell,
  neutralizeCsvFormula,
} from '../src/utils/csv.ts';

test('SPA deep-route rewrite configs exist for Vercel and Netlify/Cloudflare Pages', () => {
  const vercelPath = path.resolve('vercel.json');
  assert.equal(fs.existsSync(vercelPath), true, 'Expected vercel.json to exist');
  const vercelConfig = JSON.parse(fs.readFileSync(vercelPath, 'utf8'));
  assert.ok(Array.isArray(vercelConfig.rewrites), 'vercel.json must define rewrites');
  assert.ok(
    vercelConfig.rewrites.some((rule) => rule.destination === '/index.html'),
    'vercel.json must rewrite SPA deep routes to /index.html',
  );

  const redirectsPath = path.resolve('public/_redirects');
  assert.equal(
    fs.existsSync(redirectsPath),
    true,
    'Expected public/_redirects to exist',
  );
  const redirects = fs.readFileSync(redirectsPath, 'utf8');
  assert.match(
    redirects,
    /\/\*\s+\/index\.html\s+200/,
    'public/_redirects must fall back to /index.html with HTTP 200',
  );
});

test('App.tsx lazy-loads route pages and vite.config.ts splits vendor chunks', () => {
  const appSrc = fs.readFileSync(path.resolve('src/App.tsx'), 'utf8');
  assert.match(appSrc, /\bSuspense\b/);
  assert.match(appSrc, /\blazy\(/);

  for (const page of [
    'OverviewPage',
    'KycQueuePage',
    'LiveRadarPage',
    'UsersPage',
    'DispatchesPage',
    'FinancialsPage',
    'RateCardsPage',
    'AuditLogsPage',
    'LoginPage',
    'MfaChallengePage',
    'MfaEnrollPage',
    'UnauthorizedPage',
  ]) {
    assert.match(
      appSrc,
      new RegExp(`const\\s+${page}\\s*=\\s*lazy\\(`),
      `Expected ${page} to be lazy-loaded in App.tsx`,
    );
  }

  const viteSrc = fs.readFileSync(path.resolve('vite.config.ts'), 'utf8');
  assert.match(viteSrc, /manualChunks/);
  assert.match(viteSrc, /'vendor-react'/);
  assert.match(viteSrc, /'vendor-supabase'/);
});

test('CSV helper neutralizes formula injection and escapes cells per RFC-4180', () => {
  // Formula triggers prefixed with single quote
  assert.equal(neutralizeCsvFormula('=SUM(A1:A2)'), "'=SUM(A1:A2)");
  assert.equal(neutralizeCsvFormula('+1+1'), "'+1+1");
  assert.equal(neutralizeCsvFormula('-100'), "'-100");
  assert.equal(neutralizeCsvFormula('@cmd'), "'@cmd");
  assert.equal(neutralizeCsvFormula('\t=1'), "'\t=1");
  assert.equal(neutralizeCsvFormula('  =HYPERLINK("x")'), '\'  =HYPERLINK("x")');
  assert.equal(neutralizeCsvFormula('Safe text'), 'Safe text');

  // RFC-4180 quoting and quote doubling
  assert.equal(escapeCsvCell(null), '');
  assert.equal(escapeCsvCell(undefined), '');
  assert.equal(escapeCsvCell(1250), '1250');
  assert.equal(escapeCsvCell('Dhaka, BD'), '"Dhaka, BD"');
  assert.equal(escapeCsvCell('Say "Hi"'), '"Say ""Hi"""');
  assert.equal(escapeCsvCell('line1\nline2'), '"line1\nline2"');
  assert.equal(
    escapeCsvCell('=HYPERLINK("https://evil.example","Click")'),
    '"\'=HYPERLINK(""https://evil.example"",""Click"")"',
  );

  const csv = buildCsv(
    ['id', 'note', 'amount'],
    [
      ['tx-1', '=1+1', 500],
      ['tx-2', { workshop: 'A, "B"' }, 750],
    ],
  );
  assert.equal(
    csv,
    'id,note,amount\r\ntx-1,\'=1+1,500\r\ntx-2,"{""workshop"":""A, \\""B\\""""}",750\r\n',
  );
});

test('FinancialsPage and AuditLogsPage wire safe CSV export to live rows', () => {
  const finSrc = fs.readFileSync(path.resolve('src/pages/FinancialsPage.tsx'), 'utf8');
  const auditSrc = fs.readFileSync(path.resolve('src/pages/AuditLogsPage.tsx'), 'utf8');

  assert.match(finSrc, /from '\.\.\/utils\/csv'/);
  assert.match(finSrc, /downloadCsv\(/);
  assert.match(finSrc, /Export CSV/);
  assert.match(finSrc, /rows\.map\(/);

  assert.match(auditSrc, /from '\.\.\/utils\/csv'/);
  assert.match(auditSrc, /downloadCsv\(/);
  assert.match(auditSrc, /Export CSV/);
  assert.match(auditSrc, /JSON\.stringify\(log\.payload \?\? \{\}\)/);
});
