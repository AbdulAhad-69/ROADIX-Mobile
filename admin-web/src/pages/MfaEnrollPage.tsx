import { useEffect, useState, type FormEvent } from 'react';
import { Navigate } from 'react-router-dom';
import { supabaseClient } from '../lib/supabase';
import { useAdminAuth } from '../auth/AdminAuthContext';

export function MfaEnrollPage() {
  const { status, refreshSessionContext, signOut } = useAdminAuth();
  const [factorId, setFactorId] = useState<string | null>(null);
  const [qrCode, setQrCode] = useState<string | null>(null);
  const [secret, setSecret] = useState<string | null>(null);
  const [code, setCode] = useState('');
  const [loadingEnroll, setLoadingEnroll] = useState(false);
  const [verifying, setVerifying] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  useEffect(() => {
    if (status !== 'mfa_enroll_required' || !supabaseClient || factorId) return;
    let active = true;

    async function enrollTotp() {
      if (!supabaseClient) return;
      setLoadingEnroll(true);
      setErrorMessage(null);
      const { data, error } = await supabaseClient.auth.mfa.enroll({
        factorType: 'totp',
        friendlyName: 'ROADIX Admin Authenticator',
      });
      if (!active) return;
      if (error || !data) {
        setErrorMessage(error?.message ?? 'Could not initialize TOTP enrollment.');
      } else {
        setFactorId(data.id);
        setQrCode(data.totp.qr_code);
        setSecret(data.totp.secret);
      }
      setLoadingEnroll(false);
    }

    void enrollTotp();
    return () => {
      active = false;
    };
  }, [status, factorId]);

  if (status === 'authenticated_mfa') return <Navigate to="/overview" replace />;
  if (status === 'mfa_challenge_required') {
    return <Navigate to="/mfa-challenge" replace />;
  }
  if (status === 'unauthorized') return <Navigate to="/unauthorized" replace />;
  if (status === 'unauthenticated' || status === 'unconfigured') {
    return <Navigate to="/login" replace />;
  }

  async function handleVerify(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!supabaseClient || !factorId || verifying) return;
    const cleanCode = code.replace(/\s+/g, '');
    if (!/^\d{6}$/.test(cleanCode)) {
      setErrorMessage('Enter the 6-digit code from your authenticator app.');
      return;
    }

    setVerifying(true);
    setErrorMessage(null);
    try {
      const challenge = await supabaseClient.auth.mfa.challenge({ factorId });
      if (challenge.error || !challenge.data) {
        setErrorMessage(
          challenge.error?.message ?? 'Failed to start TOTP challenge.',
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
    <main className="command-viewport">
      <section className="command-card" aria-labelledby="mfa-enroll-title">
        <div className="command-header">
          <span className="brand-badge">ROADIX ADMIN</span>
          <span className="env-pill">TOTP ENROLLMENT</span>
        </div>

        <h1 id="mfa-enroll-title" className="command-title">
          Enroll Authenticator App
        </h1>
        <p className="command-subtitle">
          Every ROADIX administrator must enroll and verify a TOTP authenticator
          factor before accessing administrative operations.
        </p>

        {errorMessage && (
          <div className="notice-banner notice-error" role="alert">
            {errorMessage}
          </div>
        )}

        {loadingEnroll && (
          <div className="notice-banner notice-info" role="status">
            Generating TOTP provisioning key...
          </div>
        )}

        {qrCode && (
          <div className="mfa-qr-panel">
            <img
              src={qrCode}
              alt="TOTP Authenticator QR Code"
              className="mfa-qr-image"
            />
            {secret && (
              <div className="mfa-secret-box">
                <span className="status-label">Manual Setup Secret</span>
                <code className="mfa-secret-code">{secret}</code>
              </div>
            )}
          </div>
        )}

        <form className="command-form" onSubmit={handleVerify} noValidate>
          <label className="field-label">
            <span>6-Digit Verification Code</span>
            <input
              type="text"
              inputMode="numeric"
              autoComplete="one-time-code"
              maxLength={6}
              value={code}
              onChange={(e) => setCode(e.target.value)}
              placeholder="000000"
              disabled={!factorId || verifying}
              required
            />
          </label>

          <button
            type="submit"
            className="primary-button"
            disabled={!factorId || verifying}
          >
            {verifying ? 'Verifying TOTP...' : 'Verify & Activate MFA'}
          </button>

          <button
            type="button"
            className="secondary-button"
            onClick={() => void signOut()}
          >
            Sign Out
          </button>
        </form>
      </section>
    </main>
  );
}
