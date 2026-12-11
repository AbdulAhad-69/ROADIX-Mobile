import { Navigate, useLocation } from 'react-router-dom';
import type { ReactNode } from 'react';
import { useAdminAuth } from '../auth/AdminAuthContext';

interface ProtectedAdminRouteProps {
  children: ReactNode;
}

/**
 * Fail-closed administrative route boundary backed by Phase 2
 * `get_my_account_context()` and `is_admin_mfa()` server RPCs.
 *
 * Protected routes are accessible ONLY when the backend confirms:
 * - active, non-anonymous `role = 'admin'`
 * - valid non-revoked session (`session_valid = true`)
 * - verified TOTP factor + `aal2` + `amr` containing `totp` (`is_admin_mfa = true`)
 */
export function ProtectedAdminRoute({ children }: ProtectedAdminRouteProps) {
  const location = useLocation();
  const { status, blockReason } = useAdminAuth();

  if (status === 'loading') {
    return (
      <main className="command-viewport">
        <section className="command-card" aria-busy="true">
          <div className="command-header">
            <span className="brand-badge">ROADIX ADMIN</span>
            <span className="env-pill">VERIFYING SESSION</span>
          </div>
          <h1 className="command-title">Validating Admin Access</h1>
          <p className="command-subtitle">
            Checking canonical account status, session revocation cutoff, and
            TOTP MFA enforcement with the backend.
          </p>
        </section>
      </main>
    );
  }

  if (status === 'authenticated_mfa') {
    return <>{children}</>;
  }

  if (status === 'mfa_enroll_required') {
    return (
      <Navigate
        to="/mfa-enroll"
        replace
        state={{ from: location.pathname }}
      />
    );
  }

  if (status === 'mfa_challenge_required') {
    return (
      <Navigate
        to="/mfa-challenge"
        replace
        state={{ from: location.pathname }}
      />
    );
  }

  if (status === 'unauthorized') {
    return (
      <Navigate
        to="/unauthorized"
        replace
        state={{ from: location.pathname, reason: blockReason }}
      />
    );
  }

  return (
    <Navigate
      to="/login"
      replace
      state={{ from: location.pathname, reason: 'auth_required' }}
    />
  );
}
