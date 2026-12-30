import type { ReactNode } from 'react';
import { IconKyc, IconLock, IconRadar } from './Icons';

interface AuthShowcaseShellProps {
  badge: string;
  titleId: string;
  title: string;
  subtitle: string;
  children: ReactNode;
}

const RULER_TICKS = Array.from({ length: 28 }, (_, i) => i);

export function AuthShowcaseShell({
  badge,
  titleId,
  title,
  subtitle,
  children,
}: AuthShowcaseShellProps) {
  return (
    <div className="auth-bento-viewport">
      <header className="auth-floating-bar">
        <div className="mira-brand">
          <img
            src="/roadix-icon.png"
            alt="ROADIX"
            className="mira-brand-icon"
            width={32}
            height={32}
          />
          <span className="mira-brand-word">roadix</span>
          <span className="mira-brand-sub">admin</span>
        </div>
        <span className="env-pill">AAL2 PROTECTED</span>
      </header>

      <main className="auth-bento-center">
        <div className="auth-bento-grid">
          <aside className="auth-dark-card" aria-label="ROADIX Operations overview">
            <div className="mira-dark-glow" aria-hidden="true" />

            <div>
              <span className="auth-dark-eyebrow">
                <span className="mira-eyebrow-dot" aria-hidden="true" />
                Operations Command · Bangladesh
              </span>
              <h2 className="auth-dark-headline">
                Roadside control. <span>Calm precision.</span>
              </h2>
              <p className="auth-dark-desc">
                Real-time dispatch radar, private technician verification,
                settlement auditing, and role governance — built for rapid
                emergency response.
              </p>
            </div>

            <div className="mira-ruler-wrap" aria-hidden="true">
              <div className="mira-ruler-ticks">
                {RULER_TICKS.map((idx) => (
                  <span
                    key={idx}
                    className={`mira-tick${idx === 19 ? ' active' : idx % 5 === 0 ? ' major' : ''}`}
                  />
                ))}
              </div>
              <div className="mira-ruler-labels">
                <span>DISPATCH</span>
                <span>KYC</span>
                <span>LEDGER</span>
                <span>AUDIT</span>
              </div>
            </div>

            <ul className="auth-cap-list">
              <li>
                <span className="auth-cap-icon">
                  <IconRadar size={15} />
                </span>
                <div>
                  <strong>Live Emergency Radar</strong>
                  <span>Track active breakdowns and verified workshops in real time.</span>
                </div>
              </li>
              <li>
                <span className="auth-cap-icon">
                  <IconKyc size={15} />
                </span>
                <div>
                  <strong>Private KYC Review</strong>
                  <span>Short-lived signed document previews with audit logging.</span>
                </div>
              </li>
              <li>
                <span className="auth-cap-icon">
                  <IconLock size={15} />
                </span>
                <div>
                  <strong>Mandatory AAL2 TOTP</strong>
                  <span>Server-side role validation and authenticator verification.</span>
                </div>
              </li>
            </ul>
          </aside>

          <section className="auth-light-card" aria-labelledby={titleId}>
            <div className="auth-card-head">
              <div className="auth-card-brand">
                <img
                  src="/roadix-logo.png"
                  alt="ROADIX logo"
                  className="auth-card-logo"
                  width={28}
                  height={28}
                />
                <span className="mira-brand-word" style={{ fontSize: 16 }}>
                  roadix
                </span>
              </div>
              <span className="env-pill">{badge}</span>
            </div>

            <h1 id={titleId} className="auth-card-title">
              {title}
            </h1>
            <p className="auth-card-subtitle">{subtitle}</p>

            {children}
          </section>
        </div>
      </main>
    </div>
  );
}
