import { useState, type ComponentType, type ReactNode } from 'react';
import { Link, NavLink } from 'react-router-dom';
import { useAdminAuth } from '../auth/AdminAuthContext';
import {
  IconAudit,
  IconClose,
  IconDispatches,
  IconFinancials,
  IconKyc,
  IconLogOut,
  IconMenu,
  IconOverview,
  IconRadar,
  IconRateCards,
  IconUsers,
} from './Icons';

interface NavItem {
  to: string;
  label: string;
  fullLabel: string;
  icon: ComponentType<{ size?: number }>;
}

const ADMIN_NAV_ITEMS: readonly NavItem[] = [
  { to: '/overview', label: 'Overview', fullLabel: 'Operations Overview', icon: IconOverview },
  { to: '/radar', label: 'Radar', fullLabel: 'Live Emergency Radar', icon: IconRadar },
  { to: '/dispatches', label: 'Dispatches', fullLabel: 'Dispatch Oversight', icon: IconDispatches },
  { to: '/kyc', label: 'KYC', fullLabel: 'Mechanic KYC Queue', icon: IconKyc },
  { to: '/users', label: 'Users', fullLabel: 'Account Roster', icon: IconUsers },
  { to: '/financials', label: 'Financials', fullLabel: 'Settlement Ledger', icon: IconFinancials },
  { to: '/rate-cards', label: 'Rates', fullLabel: 'Diagnostic Rate Cards', icon: IconRateCards },
  { to: '/audit-logs', label: 'Audit', fullLabel: 'Immutable Audit Logs', icon: IconAudit },
];

function getInitials(label: string): string {
  const clean = label.trim();
  if (!clean) return 'AD';
  const local = clean.split('@')[0] ?? clean;
  const parts = local.split(/[._-]+/).filter(Boolean);
  if (parts.length >= 2) return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
  return local.slice(0, 2).toUpperCase();
}

function getShortOperator(label: string): string {
  const local = (label.split('@')[0] ?? label).trim();
  if (!local) return 'Operator';
  return local.length > 16 ? `${local.slice(0, 15)}…` : local;
}

export function AdminLayout({ children }: { children: ReactNode }) {
  const { session, accountContext, signOut } = useAdminAuth();
  const [drawerOpen, setDrawerOpen] = useState(false);

  const operatorLabel =
    session?.user.email ?? accountContext?.user_id ?? 'Admin';

  return (
    <div className="mira-shell">
      <div className="mira-topbar-wrap">
        <header className="mira-topbar" aria-label="Administrative navigation">
          <Link to="/overview" className="mira-brand">
            <img
              src="/roadix-icon.png"
              alt="ROADIX"
              className="mira-brand-icon"
              width={32}
              height={32}
            />
            <span className="mira-brand-word">roadix</span>
            <span className="mira-brand-sub">admin</span>
          </Link>

          <nav className="mira-nav-track" aria-label="Primary modules">
            {ADMIN_NAV_ITEMS.map((item) => (
              <NavLink
                key={item.to}
                to={item.to}
                className={({ isActive }) =>
                  `mira-nav-pill${isActive ? ' active' : ''}`
                }
              >
                {item.label}
              </NavLink>
            ))}
          </nav>

          <div className="mira-topbar-right">
            <div className="mira-user-chip" title={`AAL2 Verified • ${operatorLabel}`}>
              <span className="mira-avatar" aria-hidden="true">
                {getInitials(operatorLabel)}
              </span>
              <span className="mira-user-label">
                {getShortOperator(operatorLabel)}
              </span>
            </div>
            <button
              type="button"
              className="mira-signout-pill"
              onClick={() => void signOut()}
            >
              <span>Sign out</span>
            </button>
            <button
              type="button"
              className="mira-menu-toggle"
              aria-label="Open navigation menu"
              onClick={() => setDrawerOpen(true)}
            >
              <IconMenu size={18} />
            </button>
          </div>
        </header>
      </div>

      {drawerOpen && (
        <>
          <div
            className="mira-drawer-backdrop"
            aria-hidden="true"
            onClick={() => setDrawerOpen(false)}
          />
          <aside className="mira-mobile-drawer" aria-label="Mobile navigation">
            <div className="mira-drawer-head">
              <div className="mira-brand">
                <img
                  src="/roadix-icon.png"
                  alt="ROADIX"
                  className="mira-brand-icon"
                  width={30}
                  height={30}
                />
                <span className="mira-brand-word">roadix</span>
              </div>
              <button
                type="button"
                className="mira-menu-toggle"
                style={{ display: 'inline-flex' }}
                aria-label="Close navigation menu"
                onClick={() => setDrawerOpen(false)}
              >
                <IconClose size={17} />
              </button>
            </div>

            <nav className="mira-drawer-nav">
              {ADMIN_NAV_ITEMS.map((item) => {
                const Icon = item.icon;
                return (
                  <NavLink
                    key={item.to}
                    to={item.to}
                    onClick={() => setDrawerOpen(false)}
                    className={({ isActive }) =>
                      `mira-drawer-link${isActive ? ' active' : ''}`
                    }
                  >
                    <Icon size={17} />
                    <span>{item.fullLabel}</span>
                  </NavLink>
                );
              })}
            </nav>

            <div className="mira-drawer-footer">
              <div className="mira-user-chip" style={{ maxWidth: '100%' }}>
                <span className="mira-avatar">{getInitials(operatorLabel)}</span>
                <span className="mira-user-label">{operatorLabel}</span>
              </div>
              <button
                type="button"
                className="mira-signout-pill"
                style={{ justifyContent: 'center' }}
                onClick={() => void signOut()}
              >
                <IconLogOut size={15} />
                <span>Sign out</span>
              </button>
            </div>
          </aside>
        </>
      )}

      <main className="admin-main">{children}</main>
    </div>
  );
}
