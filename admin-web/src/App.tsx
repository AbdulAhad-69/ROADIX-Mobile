import { lazy, Suspense, type ReactNode } from 'react';
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
import { AdminAuthProvider } from './auth/AdminAuthContext';
import { AdminLayout } from './components/AdminLayout';
import { ProtectedAdminRoute } from './routes/ProtectedAdminRoute';

const AuditLogsPage = lazy(() =>
  import('./pages/AuditLogsPage').then((m) => ({ default: m.AuditLogsPage })),
);
const DispatchesPage = lazy(() =>
  import('./pages/DispatchesPage').then((m) => ({ default: m.DispatchesPage })),
);
const FinancialsPage = lazy(() =>
  import('./pages/FinancialsPage').then((m) => ({ default: m.FinancialsPage })),
);
const KycQueuePage = lazy(() =>
  import('./pages/KycQueuePage').then((m) => ({ default: m.KycQueuePage })),
);
const LiveRadarPage = lazy(() =>
  import('./pages/LiveRadarPage').then((m) => ({ default: m.LiveRadarPage })),
);
const LoginPage = lazy(() =>
  import('./pages/LoginPage').then((m) => ({ default: m.LoginPage })),
);
const MfaChallengePage = lazy(() =>
  import('./pages/MfaChallengePage').then((m) => ({
    default: m.MfaChallengePage,
  })),
);
const MfaEnrollPage = lazy(() =>
  import('./pages/MfaEnrollPage').then((m) => ({ default: m.MfaEnrollPage })),
);
const OverviewPage = lazy(() =>
  import('./pages/OverviewPage').then((m) => ({ default: m.OverviewPage })),
);
const RateCardsPage = lazy(() =>
  import('./pages/RateCardsPage').then((m) => ({ default: m.RateCardsPage })),
);
const UnauthorizedPage = lazy(() =>
  import('./pages/UnauthorizedPage').then((m) => ({
    default: m.UnauthorizedPage,
  })),
);
const UsersPage = lazy(() =>
  import('./pages/UsersPage').then((m) => ({ default: m.UsersPage })),
);

function RouteLoadingFallback() {
  return (
    <div className="route-fallback" role="status" aria-busy="true">
      <div className="notice-banner notice-info">Loading console module…</div>
    </div>
  );
}

function AdminPageShell({ children }: { children: ReactNode }) {
  return (
    <ProtectedAdminRoute>
      <AdminLayout>
        <Suspense fallback={<RouteLoadingFallback />}>{children}</Suspense>
      </AdminLayout>
    </ProtectedAdminRoute>
  );
}

export function App() {
  return (
    <AdminAuthProvider>
      <BrowserRouter>
        <Suspense
          fallback={
            <main className="command-viewport">
              <RouteLoadingFallback />
            </main>
          }
        >
          <Routes>
            <Route path="/login" element={<LoginPage />} />
            <Route path="/mfa-enroll" element={<MfaEnrollPage />} />
            <Route path="/mfa-challenge" element={<MfaChallengePage />} />
            <Route path="/unauthorized" element={<UnauthorizedPage />} />
            <Route
              path="/overview"
              element={
                <AdminPageShell>
                  <OverviewPage />
                </AdminPageShell>
              }
            />
            <Route
              path="/kyc"
              element={
                <AdminPageShell>
                  <KycQueuePage />
                </AdminPageShell>
              }
            />
            <Route
              path="/radar"
              element={
                <AdminPageShell>
                  <LiveRadarPage />
                </AdminPageShell>
              }
            />
            <Route
              path="/users"
              element={
                <AdminPageShell>
                  <UsersPage />
                </AdminPageShell>
              }
            />
            <Route
              path="/dispatches"
              element={
                <AdminPageShell>
                  <DispatchesPage />
                </AdminPageShell>
              }
            />
            <Route
              path="/financials"
              element={
                <AdminPageShell>
                  <FinancialsPage />
                </AdminPageShell>
              }
            />
            <Route
              path="/rate-cards"
              element={
                <AdminPageShell>
                  <RateCardsPage />
                </AdminPageShell>
              }
            />
            <Route
              path="/audit-logs"
              element={
                <AdminPageShell>
                  <AuditLogsPage />
                </AdminPageShell>
              }
            />
            <Route path="*" element={<Navigate to="/login" replace />} />
          </Routes>
        </Suspense>
      </BrowserRouter>
    </AdminAuthProvider>
  );
}
