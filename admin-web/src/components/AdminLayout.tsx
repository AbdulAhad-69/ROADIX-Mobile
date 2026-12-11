import { NavLink } from 'react-router-dom';
import type { ReactNode } from 'react';
import { useAdminAuth } from '../auth/AdminAuthContext';

const ADMIN_NAV_ITEMS = [
  { to: '/overview', label: 'Overview' },
  { to: '/kyc', label: 'Mechanic KYC' },
  { to: '/radar', label: 'Live Radar' },
  { to: '/users', label: 'Users' },
  { to: '/dispatches', label: 'Dispatches' },
  { to: '/financials', label: 'Financials' },
  { to: '/rate-cards', label: 'Rate Cards' },
  { to: '/audit-logs', label: 'Audit Logs' },
] as const;

export function AdminLayout({ children }: { children: ReactNode }) {
  const { session, accountContext, signOut } = useAdminAuth();

  return (
    <div className="admin-shell">
      <aside className="admin-sidebar" aria-label="Administrative navigation">
        <div className="admin-sidebar-header">
          <span className="brand-badge">ROADIX ADMIN</span>
          <span className="env-pill">AAL2 TOTP</span>
        </div>

        <nav className="admin-nav">
          {ADMIN_NAV_ITEMS.map((item) => (
            <NavLink
              key={item.to}
              to={item.to}
              className={({ isActive }) =>
                `admin-nav-link${isActive ? ' active' : ''}`
              }
            >
              {item.label}
            </NavLink>
          ))}
        </nav>

        <div className="admin-sidebar-footer">
          <div className="admin-identity">
            <span className="status-label">Verified Operator</span>
            <span className="admin-email">
              {session?.user.email ?? accountContext?.user_id ?? 'Admin'}
            </span>
          </div>
          <button
            type="button"
            className="secondary-button"
            onClick={() => void signOut()}
          >
            Sign Out
          </button>
        </div>
      </aside>

      <main className="admin-main">{children}</main>
    </div>
  );
}
