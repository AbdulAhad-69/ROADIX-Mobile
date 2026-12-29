import type { ReactNode } from 'react';
import { IconKyc, IconLock, IconRadar } from './Icons';

interface AuthShowcaseShellProps {
  badge: string;
  titleId: string;
  title: string;
  subtitle: string;
  children: ReactNode;
}

export function AuthShowcaseShell({
  badge,
  titleId,
  title,
  subtitle,
  children,
}: AuthShowcaseShellProps) {
  return (
    <main className="auth-split-viewport">
      <aside className="auth-showcase" aria-label="ROADIX Operations overview">
        <div className="auth-showcase-glow" aria-hidden="true" />
        <div className="auth-showcase-inner">
          <div className="auth-showcase-brand">
            <img
              src="/roadix-icon.png"
              alt="ROADIX"
              className="auth-showcase-icon"
              width={52}
              height={52}
            />
            <div>
              <div className="auth-showcase-wordmark">ROADIX</div>
              <div className="auth-showcase-tag">OPERATIONS COMMAND</div>
            </div>
          </div>

          <div className="auth-showcase-copy">
            <span className="auth-env-chip">
              <span className="live-dot" aria-hidden="true" />
              Bangladesh Dispatch Network
            </span>
            <h2 className="auth-showcase-headline">
              Mission control for roadside rescue operations.
            </h2>
            <p className="auth-showcase-desc">
              Real-time emergency oversight, private technician KYC review,
              settlement auditing, and access governance — unified in one
              hardened command portal.
            </p>
          </div>

          <ul className="auth-feature-list">
            <li>
              <span className="auth-feature-icon">
                <IconRadar size={18} />
              </span>
              <div>
                <strong>Live Emergency Dispatch</strong>
                <span>Monitor active breakdowns and on-duty workshops across Dhaka &amp; highways.</span>
              </div>
            </li>
            <li>
              <span className="auth-feature-icon">
                <IconKyc size={18} />
              </span>
              <div>
                <strong>Private KYC Verification</strong>
                <span>Short-lived signed document previews with immutable access audit trails.</span>
              </div>
            </li>
            <li>
              <span className="auth-feature-icon">
                <IconLock size={18} />
              </span>
              <div>
                <strong>Enforced AAL2 Security</strong>
                <span>Server-side role validation and mandatory TOTP authenticator verification.</span>
              </div>
            </li>
          </ul>

          <div className="auth-showcase-footer">
            <span>Protected Portal • Public signup disabled</span>
          </div>
        </div>
      </aside>

      <section className="auth-form-pane">
        <div className="command-card" aria-labelledby={titleId}>
          <div className="command-header">
            <div className="card-brand-lockup">
              <img
                src="/roadix-logo.png"
                alt="ROADIX logo"
                className="card-brand-logo"
                width={32}
                height={32}
              />
              <span className="card-brand-text">ROADIX</span>
            </div>
            <span className="env-pill">{badge}</span>
          </div>

          <h1 id={titleId} className="command-title">
            {title}
          </h1>
          <p className="command-subtitle">{subtitle}</p>

          {children}
        </div>
      </section>
    </main>
  );
}
