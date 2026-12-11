import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type ReactNode,
} from 'react';
import type { Session } from '@supabase/supabase-js';
import { isSupabaseConfigured, supabaseClient } from '../lib/supabase';
import {
  resolveAdminAuthState,
  type AdminAccountContext,
  type AdminAuthStatus,
  type AdminBlockReason,
} from '../types/auth';

interface AdminAuthContextValue {
  status: AdminAuthStatus;
  session: Session | null;
  accountContext: AdminAccountContext | null;
  blockReason: AdminBlockReason | null;
  lastError: string | null;
  signInWithPassword: (
    email: string,
    password: string,
  ) => Promise<{ error: string | null }>;
  refreshSessionContext: () => Promise<void>;
  signOut: () => Promise<void>;
}

const AdminAuthContext = createContext<AdminAuthContextValue | null>(null);

function parseAccountContext(raw: unknown): AdminAccountContext | null {
  if (!raw || typeof raw !== 'object') return null;
  const record = raw as Record<string, unknown>;
  return {
    user_id: typeof record.user_id === 'string' ? record.user_id : '',
    role: typeof record.role === 'string' ? record.role : null,
    is_active: record.is_active === true,
    session_valid: record.session_valid === true,
    is_nid_verified: record.is_nid_verified === true,
    is_anonymous: record.is_anonymous === true,
    has_mechanic_profile: record.has_mechanic_profile === true,
    mechanic_verified: record.mechanic_verified === true,
    workshop_name:
      typeof record.workshop_name === 'string' ? record.workshop_name : null,
    aal: typeof record.aal === 'string' ? record.aal : null,
    has_verified_totp_factor: record.has_verified_totp_factor === true,
    is_admin_mfa: record.is_admin_mfa === true,
  };
}

export function AdminAuthProvider({ children }: { children: ReactNode }) {
  const [status, setStatus] = useState<AdminAuthStatus>(
    isSupabaseConfigured ? 'loading' : 'unconfigured',
  );
  const [session, setSession] = useState<Session | null>(null);
  const [accountContext, setAccountContext] =
    useState<AdminAccountContext | null>(null);
  const [blockReason, setBlockReason] = useState<AdminBlockReason | null>(null);
  const [lastError, setLastError] = useState<string | null>(null);

  const hydrateFromSession = useCallback(async (activeSession: Session | null) => {
    if (!supabaseClient) {
      setStatus('unconfigured');
      setSession(null);
      setAccountContext(null);
      setBlockReason(null);
      return;
    }

    if (!activeSession) {
      setSession(null);
      setAccountContext(null);
      setBlockReason(null);
      setLastError(null);
      setStatus('unauthenticated');
      return;
    }

    setSession(activeSession);
    setStatus('loading');
    setLastError(null);

    try {
      const [ctxRes, mfaRes] = await Promise.all([
        supabaseClient.rpc('get_my_account_context'),
        supabaseClient.rpc('is_admin_mfa'),
      ]);

      if (ctxRes.error) {
        setAccountContext(null);
        setBlockReason('backend_verification_failed');
        setLastError(
          'Backend admin identity RPC (get_my_account_context) is unavailable or rejected this session.',
        );
        setStatus('unauthorized');
        return;
      }

      const parsed = parseAccountContext(ctxRes.data);
      const isMfaVerified = !mfaRes.error && mfaRes.data === true;
      const resolution = resolveAdminAuthState(parsed, isMfaVerified);

      setAccountContext(parsed);
      setBlockReason(resolution.blockReason);
      setStatus(resolution.status);
    } catch {
      setAccountContext(null);
      setBlockReason('backend_verification_failed');
      setLastError('Failed to verify administrator session with backend.');
      setStatus('unauthorized');
    }
  }, []);

  const refreshSessionContext = useCallback(async () => {
    if (!supabaseClient) return;
    const { data, error } = await supabaseClient.auth.getSession();
    if (error) {
      setStatus('unauthenticated');
      setSession(null);
      setAccountContext(null);
      return;
    }
    await hydrateFromSession(data.session);
  }, [hydrateFromSession]);

  useEffect(() => {
    if (!supabaseClient) return;
    let mounted = true;

    supabaseClient.auth.getSession().then(({ data }) => {
      if (mounted) {
        void hydrateFromSession(data.session);
      }
    });

    const { data: listener } = supabaseClient.auth.onAuthStateChange(
      (_event, nextSession) => {
        if (mounted) {
          void hydrateFromSession(nextSession);
        }
      },
    );

    return () => {
      mounted = false;
      listener.subscription.unsubscribe();
    };
  }, [hydrateFromSession]);

  const signInWithPassword = useCallback(
    async (email: string, password: string): Promise<{ error: string | null }> => {
      if (!supabaseClient) {
        return {
          error:
            'Admin portal environment is not configured. Set VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY.',
        };
      }
      const trimmedEmail = email.trim();
      if (!trimmedEmail || !password) {
        return { error: 'Administrator email and password are required.' };
      }

      const { data, error } = await supabaseClient.auth.signInWithPassword({
        email: trimmedEmail,
        password,
      });

      if (error || !data.session) {
        return { error: error?.message ?? 'Authentication failed.' };
      }

      await hydrateFromSession(data.session);
      return { error: null };
    },
    [hydrateFromSession],
  );

  const signOut = useCallback(async () => {
    if (supabaseClient) {
      await supabaseClient.auth.signOut({ scope: 'local' });
    }
    setSession(null);
    setAccountContext(null);
    setBlockReason(null);
    setLastError(null);
    setStatus(isSupabaseConfigured ? 'unauthenticated' : 'unconfigured');
  }, []);

  const value = useMemo<AdminAuthContextValue>(
    () => ({
      status,
      session,
      accountContext,
      blockReason,
      lastError,
      signInWithPassword,
      refreshSessionContext,
      signOut,
    }),
    [
      status,
      session,
      accountContext,
      blockReason,
      lastError,
      signInWithPassword,
      refreshSessionContext,
      signOut,
    ],
  );

  return (
    <AdminAuthContext.Provider value={value}>
      {children}
    </AdminAuthContext.Provider>
  );
}

export function useAdminAuth(): AdminAuthContextValue {
  const ctx = useContext(AdminAuthContext);
  if (!ctx) {
    throw new Error('useAdminAuth must be used inside AdminAuthProvider.');
  }
  return ctx;
}
