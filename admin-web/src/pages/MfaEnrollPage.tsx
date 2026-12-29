import { useEffect, useRef, useState, type FormEvent } from 'react';
import { Navigate } from 'react-router-dom';
import { supabaseClient } from '../lib/supabase';
import { useAdminAuth } from '../auth/AdminAuthContext';
import { AuthShowcaseShell } from '../components/AuthShowcaseShell';
import { IconAlert } from '../components/Icons';

export function MfaEnrollPage() {
  const { status, refreshSessionContext, signOut } = useAdminAuth();
  const [factorId, setFactorId] = useState<string | null>(null);
  const [qrCode, setQrCode] = useState<string | null>(null);
  const [secret, setSecret] = useState<string | null>(null);
  const [code, setCode] = useState('');
  const [loadingEnroll, setLoadingEnroll] = useState(false);
  const [verifying, setVerifying] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);
  const [attempt, setAttempt] = useState(0);
  const enrollPromiseRef = useRef<Promise<{
    id: string;
    qrCode: string;
    secret: string;
  }> | null>(null);

  useEffect(() => {
    if (status !== 'mfa_enroll_required' || !supabaseClient || factorId) {
      return;
    }
    let active = true;
    setLoadingEnroll(true);
    setErrorMessage(null);

    if (!enrollPromiseRef.current) {
      const client = supabaseClient;
      enrollPromiseRef.current = (async () => {
        // Remove stale unverified TOTP factors so retries always provision cleanly.
        const existing = await client.auth.mfa.listFactors();
        if (existing.data?.all) {
          for (const f of existing.data.all) {
            if (f.factor_type === 'totp' && f.status === 'unverified') {
              await client.auth.mfa.unenroll({ factorId: f.id });
            }
          }
        }

        const { data, error } = await client.auth.mfa.enroll({
          factorType: 'totp',
          friendlyName: 'ROADIX Admin Authenticator',
        });
        if (error || !data) {
          throw new Error(error?.message ?? 'Could not initialize TOTP enrollment.');
        }
        return {
          id: data.id,
          qrCode: data.totp.qr_code,
          secret: data.totp.secret,
        };
      })();
    }

    enrollPromiseRef.current
      .then((res) => {
        if (!active) return;
        setFactorId(res.id);
        setQrCode(res.qrCode);
        setSecret(res.secret);
      })
      .catch((err: unknown) => {
        if (!active) return;
        enrollPromiseRef.current = null;
        setErrorMessage(
          err instanceof Error ? err.message : 'Could not initialize TOTP enrollment.',
        );
      })
      .finally(() => {
        if (active) setLoadingEnroll(false);
      });

    return () => {
      active = false;
    };
  }, [status, factorId, attempt]);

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
    <AuthShowcaseShell
      badge="TOTP ENROLLMENT"
      titleId="mfa-enroll-title"
      title="Enroll Authenticator App"
      subtitle="Scan the QR code below with Google Authenticator, Authy, or 1Password to activate mandatory AAL2 protection on this administrator account."
    >
      {errorMessage && (
        <div className="notice-banner notice-error notice-row" role="alert">
          <span className="notice-inline">
            <IconAlert size={16} />
            <span>{errorMessage}</span>
          </span>
          <button
            type="button"
            className="secondary-button compact-button"
            onClick={() => {
              enrollPromiseRef.current = null;
              setAttempt((n) => n + 1);
            }}
            disabled={loadingEnroll}
          >
            Retry
          </button>
        </div>
      )}

      {loadingEnroll && (
        <div className="notice-banner notice-info" role="status">
          Generating TOTP provisioning key…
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
              <span className="status-label">Manual Setup Key</span>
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
            className="otp-input"
            disabled={!factorId || verifying}
            required
          />
        </label>

        <button
          type="submit"
          className="primary-button"
          disabled={!factorId || verifying}
        >
          {verifying ? 'Verifying TOTP…' : 'Verify & Activate MFA'}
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
