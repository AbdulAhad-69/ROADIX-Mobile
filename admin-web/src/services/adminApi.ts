import { supabaseClient } from '../lib/supabase';
import type {
  ActiveMechanicRow,
  AdminDispatchRow,
  AdminTransactionRow,
  AdminUserRow,
  AuditLogRow,
  DashboardMetrics,
  DispatchOverrideAction,
  DispatchStatusFilter,
  KycDocumentType,
  KycSignedUrlResponse,
  RateCardRow,
  RevokeSessionResponse,
  TransactionStatusFilter,
  UserRoleFilter,
  VehicleClass,
  VerificationQueueRow,
  VerificationStatusFilter,
} from '../types/admin';

function requireClient() {
  if (!supabaseClient) {
    throw new Error(
      'Supabase client is not configured. Set VITE_SUPABASE_URL and VITE_SUPABASE_ANON_KEY.',
    );
  }
  return supabaseClient;
}

function formatError(err: { message?: string } | unknown, fallback: string): string {
  if (err && typeof err === 'object' && 'message' in err) {
    const msg = String((err as { message?: unknown }).message ?? '').trim();
    if (msg.length > 0) return msg;
  }
  return fallback;
}

async function extractEdgeFunctionError(
  error: unknown,
  data: unknown,
  fallback: string,
): Promise<string> {
  if (data && typeof data === 'object' && 'error' in data) {
    const msg = String((data as { error?: unknown }).error ?? '').trim();
    if (msg.length > 0) return msg;
  }
  if (error && typeof error === 'object' && 'context' in error) {
    const ctx = (error as { context?: unknown }).context;
    if (ctx && typeof ctx === 'object' && 'json' in ctx && typeof (ctx as Response).json === 'function') {
      try {
        const body = (await (ctx as Response).clone().json()) as { error?: unknown };
        const msg = String(body?.error ?? '').trim();
        if (msg.length > 0) return msg;
      } catch {
        // Ignore non-JSON error responses and fall through to standard error message.
      }
    }
  }
  return formatError(error, fallback);
}

export const adminApi = {
  async getDashboardMetrics(windowDays = 30): Promise<DashboardMetrics> {
    const client = requireClient();
    const { data, error } = await client.rpc('admin_get_dashboard_metrics', {
      p_window_days: windowDays,
    });
    if (error || !data) {
      throw new Error(formatError(error, 'Failed to load dashboard metrics.'));
    }
    return data as DashboardMetrics;
  },

  async listVerifications(params: {
    status?: VerificationStatusFilter;
    limit?: number;
    offset?: number;
  }): Promise<VerificationQueueRow[]> {
    const client = requireClient();
    const { data, error } = await client.rpc('admin_list_verifications', {
      p_status: params.status ? params.status : null,
      p_limit: params.limit ?? 50,
      p_offset: params.offset ?? 0,
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to load KYC verification queue.'));
    }
    return (data ?? []) as VerificationQueueRow[];
  },

  async reviewVerification(params: {
    mechanicId: string;
    approved: boolean;
    reason: string;
  }): Promise<void> {
    const client = requireClient();
    const { error } = await client.rpc('review_mechanic_verification', {
      p_mechanic_id: params.mechanicId,
      p_approved: params.approved,
      p_reason: params.reason.trim(),
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to submit verification decision.'));
    }
  },

  async getKycSignedUrl(params: {
    mechanicId: string;
    documentType: KycDocumentType;
  }): Promise<KycSignedUrlResponse> {
    const client = requireClient();
    const { data, error } = await client.functions.invoke('admin-kyc-signed-url', {
      body: {
        mechanic_id: params.mechanicId,
        document_type: params.documentType,
      },
    });
    if (error || !data || typeof (data as { signed_url?: unknown }).signed_url !== 'string') {
      throw new Error(
        await extractEdgeFunctionError(
          error,
          data,
          'Failed to fetch signed KYC document URL.',
        ),
      );
    }
    return data as KycSignedUrlResponse;
  },

  async listUsers(params: {
    role?: UserRoleFilter;
    isActive?: boolean | null;
    search?: string;
    limit?: number;
    offset?: number;
  }): Promise<AdminUserRow[]> {
    const client = requireClient();
    const { data, error } = await client.rpc('admin_list_users', {
      p_role: params.role ? params.role : null,
      p_is_active: params.isActive ?? null,
      p_search: params.search?.trim() ? params.search.trim() : null,
      p_limit: params.limit ?? 50,
      p_offset: params.offset ?? 0,
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to load users.'));
    }
    return (data ?? []) as AdminUserRow[];
  },

  async setUserActive(params: {
    targetUserId: string;
    isActive: boolean;
    reason: string;
  }): Promise<void> {
    const client = requireClient();
    const { error } = await client.rpc('admin_set_user_active', {
      p_target_user_id: params.targetUserId,
      p_is_active: params.isActive,
      p_reason: params.reason.trim(),
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to update account status.'));
    }
  },

  async setUserRole(params: {
    targetUserId: string;
    newRole: 'motorist' | 'mechanic' | 'admin';
  }): Promise<void> {
    const client = requireClient();
    const { error } = await client.rpc('set_user_role', {
      p_target_user_id: params.targetUserId,
      p_new_role: params.newRole,
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to update user role.'));
    }
  },

  async revokeUserSessions(params: {
    targetUserId: string;
    reason: string;
  }): Promise<RevokeSessionResponse> {
    const client = requireClient();
    const { data, error } = await client.functions.invoke('admin-revoke-session', {
      body: {
        target_user_id: params.targetUserId,
        reason: params.reason.trim(),
      },
    });
    if (error || !data || (data as { revoked?: unknown }).revoked !== true) {
      throw new Error(
        await extractEdgeFunctionError(
          error,
          data,
          'Failed to revoke user sessions.',
        ),
      );
    }
    return data as RevokeSessionResponse;
  },

  async listDispatches(params: {
    status?: DispatchStatusFilter;
    limit?: number;
    offset?: number;
  }): Promise<AdminDispatchRow[]> {
    const client = requireClient();
    const { data, error } = await client.rpc('admin_list_dispatches', {
      p_status: params.status ? params.status : null,
      p_limit: params.limit ?? 50,
      p_offset: params.offset ?? 0,
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to load dispatches.'));
    }
    return (data ?? []) as AdminDispatchRow[];
  },

  async overrideDispatch(params: {
    requestId: string;
    action: DispatchOverrideAction;
    reason: string;
  }): Promise<void> {
    const client = requireClient();
    const { error } = await client.rpc('admin_override_service_request', {
      p_request_id: params.requestId,
      p_action: params.action,
      p_reason: params.reason.trim(),
      p_metadata: { source: 'roadix-admin-web' },
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to override service request.'));
    }
  },

  async listActiveMechanics(params?: {
    limit?: number;
    offset?: number;
  }): Promise<ActiveMechanicRow[]> {
    const client = requireClient();
    const { data, error } = await client.rpc('admin_list_active_mechanics', {
      p_limit: params?.limit ?? 100,
      p_offset: params?.offset ?? 0,
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to load active mechanics.'));
    }
    return (data ?? []) as ActiveMechanicRow[];
  },

  async listTransactions(params: {
    status?: TransactionStatusFilter;
    limit?: number;
    offset?: number;
  }): Promise<AdminTransactionRow[]> {
    const client = requireClient();
    const { data, error } = await client.rpc('admin_list_transactions', {
      p_status: params.status ? params.status : null,
      p_limit: params.limit ?? 50,
      p_offset: params.offset ?? 0,
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to load transactions.'));
    }
    return (data ?? []) as AdminTransactionRow[];
  },

  async listRateCards(): Promise<RateCardRow[]> {
    const client = requireClient();
    const { data, error } = await client
      .from('standard_rate_cards')
      .select(
        'id, fault_type, vehicle_type, base_diagnostic_fee, max_diagnostic_fee, currency, created_at',
      )
      .order('vehicle_type', { ascending: true })
      .order('fault_type', { ascending: true });
    if (error) {
      throw new Error(formatError(error, 'Failed to load standard rate cards.'));
    }
    return (data ?? []) as RateCardRow[];
  },

  async upsertRateCard(params: {
    faultType: string;
    vehicleType: VehicleClass;
    baseFee: number;
    maxFee: number;
    currency: string;
    reason: string;
  }): Promise<void> {
    const client = requireClient();
    const { error } = await client.rpc('admin_upsert_rate_card', {
      p_fault_type: params.faultType.trim(),
      p_vehicle_type: params.vehicleType,
      p_base_diagnostic_fee: params.baseFee,
      p_max_diagnostic_fee: params.maxFee,
      p_currency: params.currency.trim().toUpperCase() || 'BDT',
      p_reason: params.reason.trim(),
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to save rate card.'));
    }
  },

  async listAuditLogs(params: {
    action?: string;
    targetEntity?: string;
    limit?: number;
    offset?: number;
  }): Promise<AuditLogRow[]> {
    const client = requireClient();
    const { data, error } = await client.rpc('admin_list_audit_logs', {
      p_action: params.action?.trim() ? params.action.trim() : null,
      p_target_entity: params.targetEntity?.trim()
        ? params.targetEntity.trim()
        : null,
      p_limit: params.limit ?? 50,
      p_offset: params.offset ?? 0,
    });
    if (error) {
      throw new Error(formatError(error, 'Failed to load audit logs.'));
    }
    return (data ?? []) as AuditLogRow[];
  },
};
