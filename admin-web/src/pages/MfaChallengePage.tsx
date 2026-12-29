import { useEffect, useState, type FormEvent } from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { supabaseClient } from '../lib/supabase';
import { useAdminAuth } from '../auth/AdminAuthContext';
import { AuthShowcaseShell } from '../components/AuthShowcaseShell';
import { IconAlert } from '../components/Icons';

interface LocationState {
  from?: string;
}

export function MfaChallengePage() {
  const location = useLocation();
  const state = (location.state as LocationState | null) ?? null;
  const { status, refreshSessionContext, signOut } = useAdminAuth();

  const [factorId, setFactorId] = useState<string | null>(null);
  const [code, setCode] = useState('');
  const [loadingFactors, setLoadingFactors] = useState(false);
  const [verifying, setVerifying] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  useEffect(() => {
    if (status !== 'mfa_challenge_required' || !supabaseClient) return;
    let active = true;

    async function loadTotpFactor() {
      if (!supabaseClient) return;
      setLoadingFactors(true);
      const { data, error } = await supabaseClient.auth.mfa.listFactors();
      if (!active) return;
      if (error || !data) {
        setErrorMessage(error?.message ?? 'Could not load MFA factors.');
      } else {
        const verifiedTotp = data.totp.find((f) => f.status === 'verified');
        if (!verifiedTotp) {
          setErrorMessage(
            'No verified TOTP factor found. Refreshing enrollment state…',
          );
          void refreshSessionContext();
        } else {
          setFactorId(verifiedTotp.id);
        }
      }
      setLoadingFactors(false);
    }

    void loadTotpFactor();
    return () => {
      active = false;
    };
  }, [status, refreshSessionContext]);

  if (status === 'authenticated_mfa') {
    const target =
      state?.from && state.from.startsWith('/') && state.from !== '/login'
        ? state.from
        : '/overview';
    return <Navigate to={target} replace />;
  }
  if (status === 'mfa_enroll_required') {
    return <Navigate to="/mfa-enroll" replace />;
  }
  if (status === 'unauthorized') return <Navigate to="/unauthorized" replace />;
  if (status === 'unauthenticated' || status === 'unconfigured') {
    return <Navigate to="/login" replace />;
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabaseClient || !factorId || verifying) return;

    const cleanCode = code.replace(/\s+/g, '');
    if (!/^\d{6}$/.test(cleanCode)) {
      setErrorMessage('Enter the 6-digit TOTP code from your authenticator.');
      return;
    }

    setVerifying(true);
    setErrorMessage(null);
    try {
      const challenge = await supabaseClient.auth.mfa.challenge({ factorId });
      if (challenge.error || !challenge.data) {
        setErrorMessage(
          challenge.error?.message ?? 'Could not issue MFA challenge.',
        );
        return;
      }
      const verify = await supabaseClient.auth.mfa.verify({
        factorId,
        challengeId: challenge.data.id,
        code: cleanCode,
      });
      if (verify.error) {
        setErrorMessage(verify.error.message);
        return;
      }
      await refreshSessionContext();
    } finally {
      setVerifying(false);
    }
  }

  return (
    <AuthShowcaseShell
      badge="AAL2 CHALLENGE"
      titleId="mfa-challenge-title"
      title="Verify Authenticator Code"
      subtitle="Enter the current 6-digit code from your enrolled TOTP authenticator app to elevate this session to aal2."
    >
      {errorMessage && (
        <div className="notice-banner notice-error" role="alert">
          <IconAlert size={16} />
          <span>{errorMessage}</span>
        </div>
      )}

      <form className="command-form" onSubmit={handleSubmit} noValidate>
        <label className="field-label">
          <span>TOTP Code</span>
          <input
            type="text"
            inputMode="numeric"
            autoComplete="one-time-code"
            maxLength={6}
            value={code}
            onChange={(e) => setCode(e.target.value)}
            placeholder="000000"
            className="otp-input"
            disabled={loadingFactors || !factorId || verifying}
            required
          />
        </label>

        <button
          type="submit"
          className="primary-button"
          disabled={loadingFactors || !factorId || verifying}
        >
          {verifying ? 'Verifying Code…' : 'Unlock Operations Console'}
        </button>

        <button
          type="button"
          className="secondary-button"
          onClick={() => void signOut()}
        >
          Sign Out
        </button>
      </form>
    </AuthShowcaseShell>
  );
}
