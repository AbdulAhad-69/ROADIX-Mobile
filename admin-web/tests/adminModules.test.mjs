import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

function readSrc(relPath) {
  return fs.readFileSync(path.resolve('src', relPath), 'utf8');
}

const ALL_MODULE_PAGES = [
  'pages/OverviewPage.tsx',
  'pages/KycQueuePage.tsx',
  'pages/LiveRadarPage.tsx',
  'pages/UsersPage.tsx',
  'pages/DispatchesPage.tsx',
  'pages/FinancialsPage.tsx',
  'pages/RateCardsPage.tsx',
  'pages/AuditLogsPage.tsx',
];

test('All 8 Admin module pages exist and placeholder AdminModulePage is removed', () => {
  for (const rel of ALL_MODULE_PAGES) {
    assert.equal(
      fs.existsSync(path.resolve('src', rel)),
      true,
      `Expected ${rel} to exist`,
    );
  }
  assert.equal(
    fs.existsSync(path.resolve('src/pages/AdminModulePage.tsx')),
    false,
    'Placeholder AdminModulePage.tsx should be removed',
  );
});

test('App.tsx wraps every operational route in ProtectedAdminRoute + AdminLayout', () => {
  const appSrc = readSrc('App.tsx');
  assert.match(
    appSrc,
    /<ProtectedAdminRoute>\s*<AdminLayout>\s*<Suspense[\s\S]*?>\{children\}<\/Suspense>\s*<\/AdminLayout>\s*<\/ProtectedAdminRoute>/,
  );

  for (const route of [
    '/overview',
    '/kyc',
    '/radar',
    '/users',
    '/dispatches',
    '/financials',
    '/rate-cards',
    '/audit-logs',
  ]) {
    assert.ok(appSrc.includes(`path="${route}"`), `Missing route ${route}`);
  }
});

test('adminApi.ts binds to all 9 Phase 2 Admin RPCs, 3 hardened Admin RPCs, and 2 Admin Edge Functions', () => {
  const apiSrc = readSrc('services/adminApi.ts');

  const requiredRpcs = [
    'admin_get_dashboard_metrics',
    'admin_list_verifications',
    'review_mechanic_verification',
    'admin_list_users',
    'admin_set_user_active',
    'set_user_role',
    'admin_list_dispatches',
    'admin_override_service_request',
    'admin_list_active_mechanics',
    'admin_list_transactions',
    'admin_upsert_rate_card',
    'admin_list_audit_logs',
  ];

  for (const rpc of requiredRpcs) {
    assert.ok(
      apiSrc.includes(`'${rpc}'`),
      `adminApi.ts missing backend RPC call ${rpc}`,
    );
  }

  assert.ok(
    apiSrc.includes("functions.invoke('admin-kyc-signed-url'"),
    'adminApi.ts must use admin-kyc-signed-url Edge Function',
  );
  assert.ok(
    apiSrc.includes("functions.invoke('admin-revoke-session'"),
    'adminApi.ts must use admin-revoke-session Edge Function',
  );
  assert.ok(
    apiSrc.includes('extractEdgeFunctionError'),
    'adminApi.ts must parse JSON error bodies from supabase-js FunctionsHttpError.context',
  );
});

test('Zero service_role credentials, zero public signup, zero hardcoded mock records across admin-web/src', () => {
  const walk = (dir) => {
    const out = [];
    for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) out.push(...walk(full));
      else if (entry.name.endsWith('.ts') || entry.name.endsWith('.tsx')) out.push(full);
    }
    return out;
  };

  const files = walk(path.resolve('src'));
  assert.ok(files.length >= 16);

  for (const file of files) {
    const content = fs.readFileSync(file, 'utf8');
    assert.ok(!content.includes('service_role'), `${file} must never reference service_role`);
    assert.ok(!content.includes('SUPABASE_SERVICE_ROLE_KEY'), `${file} must never reference SUPABASE_SERVICE_ROLE_KEY`);
    assert.ok(!content.includes('.auth.signUp('), `${file} must never allow public admin signup`);
    assert.ok(!content.includes('MOCK_'), `${file} must not contain mock datasets`);
  }
});

test('KYC, Users, Dispatches, and Rate Cards enforce mandatory audit reasons before mutation', () => {
  const kycSrc = readSrc('pages/KycQueuePage.tsx');
  const usersSrc = readSrc('pages/UsersPage.tsx');
  const dispatchesSrc = readSrc('pages/DispatchesPage.tsx');
  const rateCardsSrc = readSrc('pages/RateCardsPage.tsx');

  assert.match(kycSrc, /reason\.trim\(\)\.length < 3/);
  assert.match(usersSrc, /auditReason\.trim\(\)\.length < 3/);
  assert.match(dispatchesSrc, /overrideReason\.trim\(\)\.length < 3/);
  assert.match(rateCardsSrc, /reason\.trim\(\)\.length < 3/);

  // Self-suspension UI guard matches backend rule
  assert.match(usersSrc, /selected\.id === accountContext\?\.user_id/);

  // Terminal dispatches cannot be overridden
  assert.match(dispatchesSrc, /selected\.status === 'completed' \|\| selected\.status === 'cancelled'/);

  // Financials & Rate Cards honestly state missing backend mutations instead of bypassing security
  const finSrc = readSrc('pages/FinancialsPage.tsx');
  assert.match(finSrc, /Read-only ledger view/);
  assert.match(finSrc, /aamarPay/);
  assert.doesNotMatch(finSrc, /SSLCommerz/i);
  assert.match(rateCardsSrc, /no audited\s+delete RPC exists/i);
});
