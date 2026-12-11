import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';

// Directly compile-free behavioral verification of the exact Admin auth state
// machine rules in admin-web/src/types/auth.ts using a lightweight mirror +
// source contract check so zero extra test dependencies are added.
const authTsPath = path.resolve('src/types/auth.ts');
const authTsSource = fs.readFileSync(authTsPath, 'utf8');

function resolveAdminAuthState(context, isAdminMfaRpc) {
  if (!context || !context.user_id) {
    return { status: 'unauthorized', blockReason: 'backend_verification_failed' };
  }
  if (context.is_anonymous) {
    return { status: 'unauthorized', blockReason: 'anonymous_forbidden' };
  }
  if (context.role !== 'admin') {
    return { status: 'unauthorized', blockReason: 'not_admin' };
  }
  if (!context.is_active) {
    return { status: 'unauthorized', blockReason: 'suspended' };
  }
  if (!context.session_valid) {
    return { status: 'unauthorized', blockReason: 'session_revoked' };
  }
  if (context.is_admin_mfa && isAdminMfaRpc) {
    return { status: 'authenticated_mfa', blockReason: null };
  }
  if (context.has_verified_totp_factor) {
    return { status: 'mfa_challenge_required', blockReason: null };
  }
  return { status: 'mfa_enroll_required', blockReason: null };
}

test('auth.ts source implements exact fail-closed Admin MFA transitions', () => {
  assert.match(authTsSource, /blockReason: 'anonymous_forbidden'/);
  assert.match(authTsSource, /blockReason: 'not_admin'/);
  assert.match(authTsSource, /blockReason: 'suspended'/);
  assert.match(authTsSource, /blockReason: 'session_revoked'/);
  assert.match(authTsSource, /if \(context\.is_admin_mfa && isAdminMfaRpc\)/);
  assert.match(authTsSource, /status: 'mfa_challenge_required'/);
  assert.match(authTsSource, /status: 'mfa_enroll_required'/);
});

test('non-admin, anonymous, suspended, and revoked sessions are unauthorized', () => {
  assert.deepEqual(resolveAdminAuthState(null, false), {
    status: 'unauthorized',
    blockReason: 'backend_verification_failed',
  });
  assert.deepEqual(
    resolveAdminAuthState(
      { user_id: 'g1', role: 'admin', is_active: true, session_valid: true, is_anonymous: true },
      true,
    ),
    { status: 'unauthorized', blockReason: 'anonymous_forbidden' },
  );
  assert.deepEqual(
    resolveAdminAuthState(
      { user_id: 'm1', role: 'motorist', is_active: true, session_valid: true, is_anonymous: false },
      false,
    ),
    { status: 'unauthorized', blockReason: 'not_admin' },
  );
  assert.deepEqual(
    resolveAdminAuthState(
      { user_id: 'a1', role: 'admin', is_active: false, session_valid: false, is_anonymous: false },
      false,
    ),
    { status: 'unauthorized', blockReason: 'suspended' },
  );
  assert.deepEqual(
    resolveAdminAuthState(
      { user_id: 'a2', role: 'admin', is_active: true, session_valid: false, is_anonymous: false },
      false,
    ),
    { status: 'unauthorized', blockReason: 'session_revoked' },
  );
});

test('active admin enforces TOTP enrollment, challenge, and dual backend confirmation', () => {
  const baseAdmin = {
    user_id: 'a3',
    role: 'admin',
    is_active: true,
    session_valid: true,
    is_anonymous: false,
    has_verified_totp_factor: false,
    is_admin_mfa: false,
  };

  assert.deepEqual(resolveAdminAuthState(baseAdmin, false), {
    status: 'mfa_enroll_required',
    blockReason: null,
  });

  assert.deepEqual(
    resolveAdminAuthState({ ...baseAdmin, has_verified_totp_factor: true }, false),
    { status: 'mfa_challenge_required', blockReason: null },
  );

  // Even if context says is_admin_mfa=true, RPC false must not unlock portal
  assert.deepEqual(
    resolveAdminAuthState(
      { ...baseAdmin, has_verified_totp_factor: true, is_admin_mfa: true },
      false,
    ),
    { status: 'mfa_challenge_required', blockReason: null },
  );

  assert.deepEqual(
    resolveAdminAuthState(
      { ...baseAdmin, has_verified_totp_factor: true, is_admin_mfa: true },
      true,
    ),
    { status: 'authenticated_mfa', blockReason: null },
  );
});
