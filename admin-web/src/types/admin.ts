export interface DashboardMetrics {
  window_days: number;
  generated_at: string;
  users: {
    total: number;
    motorists: number;
    mechanics: number;
    admins: number;
    suspended: number;
  };
  mechanics: {
    verified: number;
    on_duty: number;
    pending_verifications: number;
  };
  dispatches: {
    active: number;
    searching: number;
    completed_in_window: number;
    cancelled_in_window: number;
  };
  financials: {
    completed_count_in_window: number;
    gross_volume_bdt_in_window: number;
  };
}

export type VerificationStatusFilter = '' | 'pending' | 'approved' | 'rejected';
export type KycDocumentType = 'nid_front' | 'nid_back' | 'trade_license';

export interface VerificationQueueRow {
  profile_id: string;
  full_name: string | null;
  workshop_name: string | null;
  workshop_address: string | null;
  is_active: boolean;
  is_verified: boolean;
  verification_status: 'pending' | 'approved' | 'rejected';
  nid_number_masked: string | null;
  trade_license_number: string | null;
  nid_front_url: string | null;
  nid_back_url: string | null;
  trade_license_url: string | null;
  rejection_reason: string | null;
  verified_at: string | null;
  verified_by: string | null;
  submitted_at: string;
  updated_at: string;
}

export interface KycSignedUrlResponse {
  signed_url: string;
  expires_in_seconds: number;
  document_type: KycDocumentType;
  mechanic_id: string;
}

export type UserRoleFilter = '' | 'motorist' | 'mechanic' | 'admin';

export interface AdminUserRow {
  id: string;
  full_name: string | null;
  email: string | null;
  phone: string | null;
  role: 'motorist' | 'mechanic' | 'admin';
  is_active: boolean;
  is_anonymous: boolean;
  is_nid_verified: boolean;
  workshop_name: string | null;
  mechanic_verified: boolean | null;
  mechanic_on_duty: boolean | null;
  created_at: string | null;
  updated_at: string | null;
}

export interface RevokeSessionResponse {
  revoked: boolean;
  target_user_id: string;
  session_not_before: string;
  sessions_deleted: number;
  refresh_tokens_deleted: number;
}

export type DispatchStatusFilter =
  | ''
  | 'active'
  | 'created'
  | 'searching'
  | 'assigned'
  | 'en_route'
  | 'arrived'
  | 'diagnosing'
  | 'quote_pending'
  | 'servicing'
  | 'completed'
  | 'cancelled';

export type DispatchOverrideAction =
  | 'reassign_searching'
  | 'cancel_request'
  | 'force_complete';

export interface AdminDispatchRow {
  id: string;
  request_code: string;
  status: string;
  fault_type: string;
  breakdown_address: string;
  latitude: number | null;
  longitude: number | null;
  search_radius_km: number;
  is_high_priority: boolean;
  motorist_id: string;
  motorist_name: string | null;
  mechanic_id: string | null;
  workshop_name: string | null;
  created_at: string;
  assigned_at: string | null;
  completed_at: string | null;
  cancelled_at: string | null;
  cancellation_reason: string | null;
}

export interface ActiveMechanicRow {
  profile_id: string;
  full_name: string | null;
  workshop_name: string;
  workshop_address: string;
  latitude: number | null;
  longitude: number | null;
  is_on_duty: boolean;
  is_verified: boolean;
  rating: number;
  total_rescues: number;
  specializations: string[];
  vehicle_specializations: string[];
  has_active_job: boolean;
  updated_at: string;
}

export type TransactionStatusFilter =
  | ''
  | 'pending'
  | 'completed'
  | 'failed'
  | 'refunded';

export interface AdminTransactionRow {
  id: string;
  request_id: string;
  request_code: string | null;
  quotation_id: string | null;
  amount: number;
  payment_method: string;
  status: string;
  gateway_transaction_id: string | null;
  motorist_id: string | null;
  mechanic_id: string | null;
  workshop_name: string | null;
  created_at: string;
}

export type VehicleClass =
  | 'Passenger Car'
  | 'Motorcycle'
  | 'Light Commercial';

export interface RateCardRow {
  id: string;
  fault_type: string;
  vehicle_type: VehicleClass;
  base_diagnostic_fee: number;
  max_diagnostic_fee: number;
  currency: string;
  created_at: string;
}

export interface AuditLogRow {
  id: string;
  admin_id: string;
  admin_name: string | null;
  action: string;
  target_entity: string;
  target_id: string | null;
  payload: Record<string, unknown>;
  created_at: string;
}
