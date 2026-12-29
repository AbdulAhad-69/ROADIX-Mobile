import { useNavigate } from 'react-router-dom';
import { useAdminAuth } from '../auth/AdminAuthContext';
import { AuthShowcaseShell } from '../components/AuthShowcaseShell';
import type { AdminBlockReason } from '../types/auth';

function describeBlockReason(
  reason: AdminBlockReason | null,
  lastError: string | null,
): { title: string; detail: string } {
  switch (reason) {
    case 'suspended':
      return {
        title: 'Administrator Account Suspended',
        detail:
          'This account has been deactivated in public.profiles.is_active and cannot access ROADIX Operations.',
      };
    case 'session_revoked':
      return {
        title: 'Session Revoked or Expired',
        detail:
          'This session predates the account revocation cutoff or is no longer active. Sign out and authenticate fresh with TOTP MFA.',
      };
    case 'anonymous_forbidden':
      return {
        title: 'Anonymous Sessions Prohibited',
        detail:
          'Anonymous authentication sessions are strictly prohibited from accessing ROADIX Administration.',
      };
    case 'not_admin':
      return {
        title: 'Administrator Role Required',
        detail:
          'Motorist and Mechanic accounts are not permitted inside the ROADIX Admin Portal. Please use the ROADIX mobile application.',
      };
    case 'backend_verification_failed':
    default:
      return {
        title: 'Administrative Access Denied',
        detail:
          lastError ??
          'Access to ROADIX Administration requires a backend-verified active admin account with mandatory TOTP MFA (aal2).',
      };
  }
}

export function UnauthorizedPage() {
  const navigate = useNavigate();
  const { blockReason, lastError, signOut } = useAdminAuth();
  const copy = describeBlockReason(blockReason, lastError);

  async function handleSignOut() {
    await signOut();
    navigate('/login', { replace: true });
  }

  return (
    <AuthShowcaseShell
      badge="ACCESS DENIED"
      titleId="unauthorized-title"
      title={copy.title}
      subtitle={copy.detail}
    >
      <button
        type="button"
        className="primary-button link-button"
        onClick={() => void handleSignOut()}
      >
        Sign Out &amp; Return to Login
      </button>
    </AuthShowcaseShell>
  );
}
