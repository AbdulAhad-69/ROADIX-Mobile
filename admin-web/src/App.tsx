import type { ReactNode } from 'react';
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
import { AdminAuthProvider } from './auth/AdminAuthContext';
import { AdminLayout } from './components/AdminLayout';
import { AuditLogsPage } from './pages/AuditLogsPage';
import { DispatchesPage } from './pages/DispatchesPage';
import { FinancialsPage } from './pages/FinancialsPage';
import { KycQueuePage } from './pages/KycQueuePage';
import { LiveRadarPage } from './pages/LiveRadarPage';
import { LoginPage } from './pages/LoginPage';
import { MfaChallengePage } from './pages/MfaChallengePage';
import { MfaEnrollPage } from './pages/MfaEnrollPage';
import { OverviewPage } from './pages/OverviewPage';
import { RateCardsPage } from './pages/RateCardsPage';
import { UnauthorizedPage } from './pages/UnauthorizedPage';
import { UsersPage } from './pages/UsersPage';
import { ProtectedAdminRoute } from './routes/ProtectedAdminRoute';

function AdminPageShell({ children }: { children: ReactNode }) {
  return (
    <ProtectedAdminRoute>
      <AdminLayout>{children}</AdminLayout>
    </ProtectedAdminRoute>
  );
}

export function App() {
  return (
    <AdminAuthProvider>
      <BrowserRouter>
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
      </BrowserRouter>
    </AdminAuthProvider>
  );
}
