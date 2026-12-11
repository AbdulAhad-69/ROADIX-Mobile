export interface AdminAccountContext {
  user_id: string;
  role: string | null;
  is_active: boolean;
  session_valid: boolean;
  is_nid_verified: boolean;
  is_anonymous: boolean;
  has_mechanic_profile: boolean;
  mechanic_verified: boolean;
  workshop_name: string | null;
  aal: string | null;
  has_verified_totp_factor: boolean;
  is_admin_mfa: boolean;
}

export type AdminAuthStatus =
  | 'unconfigured'
  | 'loading'
  | 'unauthenticated'
  | 'unauthorized'
  | 'mfa_enroll_required'
  | 'mfa_challenge_required'
  | 'authenticated_mfa';

export type AdminBlockReason =
  | 'not_admin'
  | 'suspended'
  | 'session_revoked'
  | 'anonymous_forbidden'
  | 'backend_verification_failed';

export interface AdminAuthResolution {
  status: AdminAuthStatus;
  blockReason: AdminBlockReason | null;
}

/**
 * Pure, fail-closed resolver translating backend `get_my_account_context()` +
 * `is_admin_mfa()` RPC responses into the exact Admin Portal auth state.
 * Never trusts client-side metadata or local claims alone.
 */
export function resolveAdminAuthState(
  context: AdminAccountContext | null,
  isAdminMfaRpc: boolean,
): AdminAuthResolution {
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
