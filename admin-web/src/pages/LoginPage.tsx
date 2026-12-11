import { useState, type FormEvent } from 'react';
import { Navigate, useLocation } from 'react-router-dom';
import { isSupabaseConfigured } from '../lib/supabase';
import { useAdminAuth } from '../auth/AdminAuthContext';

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
    <main className="command-viewport">
      <section className="command-card" aria-labelledby="admin-login-title">
        <div className="command-header">
          <span className="brand-badge">ROADIX ADMIN</span>
          <span className="env-pill">OPERATIONS PORTAL</span>
        </div>

        <h1 id="admin-login-title" className="command-title">
          Administrator Sign In
        </h1>
        <p className="command-subtitle">
          Controlled operations console for ROADIX Bangladesh. Mandatory TOTP
          multi-factor verification (<code>aal2</code>) is enforced server-side.
        </p>

        {!isSupabaseConfigured && (
          <div className="notice-banner notice-warning" role="status">
            Supabase environment variables are not configured. Provide{' '}
            <code>VITE_SUPABASE_URL</code> and <code>VITE_SUPABASE_ANON_KEY</code>{' '}
            in <code>admin-web/.env.local</code>.
          </div>
        )}

        {errorMessage && (
          <div className="notice-banner notice-error" role="alert">
            {errorMessage}
          </div>
        )}

        <div className="status-grid" aria-label="Portal security posture">
          <div className="status-item">
            <span className="status-label">Supabase Client</span>
            <span
              className={`status-value ${isSupabaseConfigured ? 'ok' : 'muted'}`}
            >
              {isSupabaseConfigured ? 'Configured (Anon Key)' : 'Not Configured'}
            </span>
          </div>
          <div className="status-item">
            <span className="status-label">MFA Policy</span>
            <span className="status-value locked">Mandatory TOTP (AAL2)</span>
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
              placeholder="ops.admin@roadix.app"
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
              ? 'Verifying Credentials...'
              : 'Sign In to Operations Console'}
          </button>

          <p className="form-footnote">
            Public administrator registration is disabled. Accounts are
            provisioned exclusively through controlled operations onboarding.
          </p>
        </form>
      </section>
    </main>
  );
}
