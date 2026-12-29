import { useState, type FormEvent } from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { isSupabaseConfigured } from '../lib/supabase';
import { useAdminAuth } from '../auth/AdminAuthContext';
import { AuthShowcaseShell } from '../components/AuthShowcaseShell';
import { IconAlert, IconCheckCircle, IconLock } from '../components/Icons';

interface LocationState {
  from?: string;
  reason?: string;
}

export function LoginPage() {
  const location = useLocation();
  const state = (location.state as LocationState | null) ?? null;
  const { status, signInWithPassword } = useAdminAuth();

  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [submitting, setSubmitting] = useState(false);
  const [errorMessage, setErrorMessage] = useState<string | null>(null);

  if (status === 'authenticated_mfa') {
    const target =
      state?.from && state.from.startsWith('/') && state.from !== '/login'
        ? state.from
        : '/overview';
    return <Navigate to={target} replace />;
  }
  if (status === 'mfa_enroll_required') {
    return <Navigate to="/mfa-enroll" replace state={state} />;
  }
  if (status === 'mfa_challenge_required') {
    return <Navigate to="/mfa-challenge" replace state={state} />;
  }
  if (status === 'unauthorized') {
    return <Navigate to="/unauthorized" replace state={state} />;
  }

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (submitting || !isSupabaseConfigured) return;

    setSubmitting(true);
    setErrorMessage(null);
    const { error } = await signInWithPassword(email, password);
    if (error) {
      setErrorMessage(error);
    }
    setSubmitting(false);
  }

  return (
    <AuthShowcaseShell
      badge="OPERATIONS PORTAL"
      titleId="admin-login-title"
      title="Administrator Sign In"
      subtitle="Sign in with your provisioned ROADIX administrator credentials. Mandatory TOTP verification (aal2) is enforced server-side."
    >
      {!isSupabaseConfigured && (
        <div className="notice-banner notice-warning" role="status">
          <IconAlert size={16} />
          <span>
            Supabase environment variables are missing. Set{' '}
            <code>VITE_SUPABASE_URL</code> and <code>VITE_SUPABASE_ANON_KEY</code>{' '}
            in <code>admin-web/.env</code> (copied from{' '}
            <code>admin-web/.env.example</code>).
          </span>
        </div>
      )}

      {errorMessage && (
        <div className="notice-banner notice-error" role="alert">
          <IconAlert size={16} />
          <span>{errorMessage}</span>
        </div>
      )}

      <div className="status-grid" aria-label="Portal security posture">
        <div className="status-item">
          <span className="status-label">Backend Link</span>
          <span className={`status-value ${isSupabaseConfigured ? 'ok' : 'muted'}`}>
            <IconCheckCircle size={13} />
            {isSupabaseConfigured ? 'Live (Anon Key)' : 'Not Configured'}
          </span>
        </div>
        <div className="status-item">
          <span className="status-label">MFA Policy</span>
          <span className="status-value locked">
            <IconLock size={13} />
            TOTP Required (AAL2)
          </span>
        </div>
      </div>

      <form className="command-form" onSubmit={handleSubmit} noValidate>
        <label className="field-label">
          <span>Administrator Email</span>
          <input
            type="email"
            name="email"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            placeholder="roadix.admin.demo@gmail.com"
            autoComplete="username"
            required
            disabled={!isSupabaseConfigured || submitting}
          />
        </label>

        <label className="field-label">
          <span>Password</span>
          <input
            type="password"
            name="password"
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            placeholder="Enter password"
            autoComplete="current-password"
            required
            disabled={!isSupabaseConfigured || submitting}
          />
        </label>

        <button
          type="submit"
          className="primary-button"
          disabled={!isSupabaseConfigured || submitting || status === 'loading'}
        >
          {submitting || status === 'loading'
            ? 'Verifying Credentials…'
            : 'Sign In to Operations Console'}
        </button>

        <p className="form-footnote">
          Public administrator registration is disabled. Accounts are provisioned
          exclusively through controlled operations onboarding.
        </p>
      </form>
    </AuthShowcaseShell>
  );
}
