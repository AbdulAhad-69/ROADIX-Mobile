import { useState, type ComponentType, type ReactNode } from 'react';
import { Link, NavLink, useLocation } from 'react-router-dom';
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
  IconShieldCheck,
  IconUsers,
} from './Icons';

interface NavItem {
  to: string;
  label: string;
  icon: ComponentType<{ size?: number }>;
  section: 'Operations' | 'Management' | 'Governance';
}

const ADMIN_NAV_ITEMS: readonly NavItem[] = [
  { to: '/overview', label: 'Overview', icon: IconOverview, section: 'Operations' },
  { to: '/radar', label: 'Live Radar', icon: IconRadar, section: 'Operations' },
  { to: '/dispatches', label: 'Dispatches', icon: IconDispatches, section: 'Operations' },
  { to: '/kyc', label: 'Mechanic KYC', icon: IconKyc, section: 'Management' },
  { to: '/users', label: 'Users', icon: IconUsers, section: 'Management' },
  { to: '/rate-cards', label: 'Rate Cards', icon: IconRateCards, section: 'Management' },
  { to: '/financials', label: 'Financials', icon: IconFinancials, section: 'Governance' },
  { to: '/audit-logs', label: 'Audit Logs', icon: IconAudit, section: 'Governance' },
];

const NAV_SECTIONS = ['Operations', 'Management', 'Governance'] as const;

function getOperatorInitials(emailOrId: string): string {
  const cleaned = emailOrId.trim();
  if (!cleaned) return 'AD';
  const local = cleaned.split('@')[0] ?? cleaned;
  const parts = local.split(/[._-]+/).filter(Boolean);
  if (parts.length >= 2) {
    return `${parts[0][0]}${parts[1][0]}`.toUpperCase();
  }
  return local.slice(0, 2).toUpperCase();
}

export function AdminLayout({ children }: { children: ReactNode }) {
  const { session, accountContext, signOut } = useAdminAuth();
  const location = useLocation();
  const [drawerOpen, setDrawerOpen] = useState(false);

  const operatorLabel =
    session?.user.email ?? accountContext?.user_id ?? 'Admin';
  const activeItem =
    ADMIN_NAV_ITEMS.find((item) => location.pathname.startsWith(item.to)) ??
    ADMIN_NAV_ITEMS[0];

  return (
    <div className="admin-shell">
      {drawerOpen && (
        <div
          className="sidebar-backdrop"
          aria-hidden="true"
          onClick={() => setDrawerOpen(false)}
        />
      )}

      <aside
        className={`admin-sidebar${drawerOpen ? ' open' : ''}`}
        aria-label="Administrative navigation"
      >
        <div className="admin-sidebar-header">
          <Link
            to="/overview"
            className="sidebar-brand"
            onClick={() => setDrawerOpen(false)}
          >
            <img
              src="/roadix-icon.png"
              alt="ROADIX"
              className="sidebar-brand-icon"
              width={36}
              height={36}
            />
            <div className="sidebar-brand-meta">
              <span className="sidebar-brand-name">ROADIX</span>
              <span className="sidebar-brand-sub">ADMIN COMMAND</span>
            </div>
          </Link>
          <button
            type="button"
            className="sidebar-close-btn"
            aria-label="Close navigation menu"
            onClick={() => setDrawerOpen(false)}
          >
            <IconClose size={18} />
          </button>
        </div>

        <nav className="admin-nav">
          {NAV_SECTIONS.map((section) => (
            <div key={section} className="nav-group">
              <div className="nav-group-label">{section}</div>
              {ADMIN_NAV_ITEMS.filter((item) => item.section === section).map(
                (item) => {
                  const Icon = item.icon;
                  return (
                    <NavLink
                      key={item.to}
                      to={item.to}
                      onClick={() => setDrawerOpen(false)}
                      className={({ isActive }) =>
                        `admin-nav-link${isActive ? ' active' : ''}`
                      }
                    >
                      <Icon size={17} />
                      <span>{item.label}</span>
                    </NavLink>
                  );
                },
              )}
            </div>
          ))}
        </nav>

        <div className="admin-sidebar-footer">
          <div className="operator-card">
            <div className="operator-avatar" aria-hidden="true">
              {getOperatorInitials(operatorLabel)}
            </div>
            <div className="operator-meta">
              <span className="operator-role">
                <IconShieldCheck size={12} />
                AAL2 VERIFIED
              </span>
              <span className="admin-email" title={operatorLabel}>
                {operatorLabel}
              </span>
            </div>
          </div>
          <button
            type="button"
            className="sidebar-signout-btn"
            onClick={() => void signOut()}
          >
            <IconLogOut size={16} />
            <span>Sign Out</span>
          </button>
        </div>
      </aside>

      <div className="admin-content-frame">
        <header className="admin-topbar">
          <div className="topbar-left">
            <button
              type="button"
              className="topbar-menu-btn"
              aria-label="Open navigation menu"
              onClick={() => setDrawerOpen(true)}
            >
              <IconMenu size={19} />
            </button>
            <img
              src="/roadix-logo.png"
              alt=""
              className="topbar-mobile-logo"
              width={24}
              height={24}
              aria-hidden="true"
            />
            <div className="topbar-breadcrumb">
              <span className="breadcrumb-root">{activeItem.section}</span>
              <span className="breadcrumb-sep" aria-hidden="true">/</span>
              <span className="breadcrumb-current">{activeItem.label}</span>
            </div>
          </div>

          <div className="topbar-right">
            <span className="live-status-pill">
              <span className="live-dot" aria-hidden="true" />
              SUPABASE LIVE
            </span>
            {activeItem.to !== '/radar' && (
              <Link to="/radar" className="topbar-radar-link">
                <IconRadar size={14} />
                <span>Radar</span>
              </Link>
            )}
            <span className="topbar-security-pill">
              <IconShieldCheck size={13} />
              <span>AAL2 TOTP</span>
            </span>
          </div>
        </header>

        <main className="admin-main">{children}</main>
      </div>
    </div>
  );
}
