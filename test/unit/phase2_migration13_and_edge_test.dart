import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Phase 2 — Migration 13 & Edge Function Security Contracts', () {
    late String migration13Sql;
    late String cloudinarySignTs;
    late String sslcommerzInitTs;
    late String adminRevokeSessionTs;
    late String adminKycSignedUrlTs;

    setUpAll(() {
      migration13Sql = File(
        'supabase/migrations/20261211000013_backend_identity_authorization_admin_api.sql',
      ).readAsStringSync();
      cloudinarySignTs = File(
        'supabase/functions/cloudinary-sign/index.ts',
      ).readAsStringSync();
      sslcommerzInitTs = File(
        'supabase/functions/sslcommerz-init/index.ts',
      ).readAsStringSync();
      adminRevokeSessionTs = File(
        'supabase/functions/admin-revoke-session/index.ts',
      ).readAsStringSync();
      adminKycSignedUrlTs = File(
        'supabase/functions/admin-kyc-signed-url/index.ts',
      ).readAsStringSync();
    });

    test('Migration 13 enforces canonical profiles identity and fail-closed session checks', () {
      expect(migration13Sql, contains('ADD COLUMN IF NOT EXISTS session_not_before TIMESTAMPTZ'));
      expect(migration13Sql, contains('CREATE OR REPLACE FUNCTION public.is_anonymous_user()'));
      expect(migration13Sql, contains('CREATE OR REPLACE FUNCTION public.is_active_session()'));
      expect(migration13Sql, contains('CREATE OR REPLACE FUNCTION public.is_admin()'));
      expect(migration13Sql, contains('CREATE OR REPLACE FUNCTION public.is_admin_mfa()'));
      expect(migration13Sql, contains('CREATE OR REPLACE FUNCTION public.get_my_account_context()'));
      // Verify no JWT app_metadata shortcut inside is_admin()
      final isAdminBlock = migration13Sql.substring(
        migration13Sql.indexOf('CREATE OR REPLACE FUNCTION public.is_admin()'),
        migration13Sql.indexOf('CREATE OR REPLACE FUNCTION public.is_admin_mfa()'),
      );
      expect(isAdminBlock, isNot(contains('app_metadata')));
      expect(isAdminBlock, contains("p.role = 'admin'::public.user_role"));
      expect(isAdminBlock, contains('p.is_active = TRUE'));
    });

    test('Migration 13 enforces real TOTP factor verification in auth.mfa_factors and amr', () {
      final isAdminMfaBlock = migration13Sql.substring(
        migration13Sql.indexOf('CREATE OR REPLACE FUNCTION public.is_admin_mfa()'),
        migration13Sql.indexOf('CREATE OR REPLACE FUNCTION public.get_my_account_context()'),
      );
      expect(isAdminMfaBlock, contains("COALESCE(v_jwt ->> 'aal', '') <> 'aal2'"));
      expect(isAdminMfaBlock, contains("lower(COALESCE(elem ->> 'method', '')) = 'totp'"));
      expect(isAdminMfaBlock, contains('FROM auth.mfa_factors'));
      expect(isAdminMfaBlock, contains("mf.factor_type::TEXT = 'totp'"));
      expect(isAdminMfaBlock, contains("mf.status::TEXT = 'verified'"));
    });

    test('Migration 13 defines all 9 Admin RPCs plus service_role-only session revocation helper', () {
      const requiredAdminRpcs = [
        'admin_get_dashboard_metrics',
        'admin_list_verifications',
        'admin_list_users',
        'admin_set_user_active',
        'admin_list_dispatches',
        'admin_list_active_mechanics',
        'admin_list_transactions',
        'admin_upsert_rate_card',
        'admin_list_audit_logs',
      ];
      for (final rpc in requiredAdminRpcs) {
        expect(
          migration13Sql,
          contains('CREATE OR REPLACE FUNCTION public.$rpc('),
          reason: 'Missing Admin RPC $rpc in Migration 13',
        );
      }
      expect(
        migration13Sql,
        contains('REVOKE ALL ON FUNCTION public._internal_revoke_user_sessions(UUID, UUID, TEXT) FROM PUBLIC, anon, authenticated;'),
      );
      expect(
        migration13Sql,
        contains('GRANT EXECUTE ON FUNCTION public._internal_revoke_user_sessions(UUID, UUID, TEXT) TO service_role;'),
      );
    });

    test('Migration 13 drops legacy service_requests update policies before creating unified policy', () {
      expect(
        migration13Sql,
        contains('DROP POLICY IF EXISTS service_requests_update_motorist ON public.service_requests;'),
      );
      expect(
        migration13Sql,
        contains('DROP POLICY IF EXISTS service_requests_update_mechanic ON public.service_requests;'),
      );
      expect(
        migration13Sql,
        contains('CREATE POLICY service_requests_update_authorized'),
      );
    });

    test('cloudinary-sign blocks public KYC uploads, rejects anonymous sessions, validates active context, and namespaces by user id', () {
      expect(cloudinarySignTs, contains('userClient.rpc("get_my_account_context")'));
      expect(cloudinarySignTs, contains('ctx.is_active !== true || ctx.session_valid !== true'));
      expect(cloudinarySignTs, contains('if (ctx.is_anonymous === true)'));
      expect(cloudinarySignTs, contains('Verification documents must be uploaded to private Supabase Storage.'));
      expect(cloudinarySignTs, contains(r'const folder = `${rawFolder}/${user.id}`;'));
    });

    test('sslcommerz-init enforces canonical motorist context, duplicate settlement block, 15s timeout, and failure cleanup', () {
      expect(sslcommerzInitTs, contains('userClient.rpc("get_my_account_context")'));
      expect(sslcommerzInitTs, contains('ctx.role !== "motorist"'));
      expect(sslcommerzInitTs, contains('Service request has already been settled.'));
      expect(sslcommerzInitTs, contains('io.supabase.roadix://payment-callback'));
      expect(sslcommerzInitTs, contains('export const GATEWAY_TIMEOUT_MS = 15_000;'));
      expect(sslcommerzInitTs, contains('new AbortController()'));
      expect(sslcommerzInitTs, contains('status: 504'));
      expect(sslcommerzInitTs, contains('status: 502'));
      expect(sslcommerzInitTs, contains('await markTransactionFailed();'));
      expect(sslcommerzInitTs, isNot(contains('gatewayJson.failedreason')));
    });

    test('admin-revoke-session verifies is_admin_mfa and delegates atomically to service_role helper', () {
      expect(adminRevokeSessionTs, contains('userClient.rpc("is_admin_mfa")'));
      expect(adminRevokeSessionTs, contains('_internal_revoke_user_sessions'));
      expect(adminRevokeSessionTs, isNot(contains('auth.admin.signOut(')));
    });

    test('admin-kyc-signed-url verifies is_admin_mfa, queries profile_id, enforces 60s TTL, and fail-closes on audit failure', () {
      expect(adminKycSignedUrlTs, contains('userClient.rpc("is_admin_mfa")'));
      expect(adminKycSignedUrlTs, contains('.eq("profile_id", mechanicId)'));
      expect(adminKycSignedUrlTs, contains('const SIGNED_URL_TTL_SECONDS = 60;'));
      expect(adminKycSignedUrlTs, contains(r'objectPath.startsWith(`${mechanicId}/`)'));
      expect(adminKycSignedUrlTs, contains('KYC_DOCUMENT_VIEWED'));
      expect(adminKycSignedUrlTs, contains('Failed to record mandatory KYC access audit log.'));
    });

    test('aamarPay Edge Functions enforce secrets via env, 15s timeout, trxcheck verification, and zero hardcoded credentials', () {
      final aamarPayInitTs = File('supabase/functions/aamarpay-init/index.ts').readAsStringSync();
      final aamarPayVerifyTs = File('supabase/functions/aamarpay-verify/index.ts').readAsStringSync();
      final aamarPayIpnTs = File('supabase/functions/aamarpay-ipn/index.ts').readAsStringSync();

      for (final src in [aamarPayInitTs, aamarPayVerifyTs, aamarPayIpnTs]) {
        expect(src, isNot(contains('dbb74894e82415a2f7ff0ec3a97e4183')));
        expect(src, isNot(contains('aamarpaytest')));
        expect(src, contains('export const GATEWAY_TIMEOUT_MS = 15_000;'));
      }
      expect(aamarPayInitTs, contains('userClient.rpc("get_my_account_context")'));
      expect(aamarPayInitTs, contains('jsonpost.php'));
      expect(aamarPayInitTs, contains('missing_fields'));
      expect(aamarPayVerifyTs, contains('/api/v1/trxcheck/request.php'));
      expect(aamarPayVerifyTs, contains('aamarpay_verify_trxcheck'));
      expect(aamarPayIpnTs, contains('/api/v1/trxcheck/request.php'));
      expect(aamarPayIpnTs, contains('verifyHmacSha256Hex'));
      expect(aamarPayIpnTs, contains('aamarpay_ipn_trxcheck'));
      expect(aamarPayInitTs, contains('if (ctx.is_anonymous === true)'));
      expect(aamarPayVerifyTs, contains('if (ctx.is_anonymous === true)'));
      expect(sslcommerzInitTs, contains('if (ctx.is_anonymous === true)'));
    });

    test('Migration 15 disables anonymous sessions non-destructively in is_active_session()', () {
      final migration15Sql = File(
        'supabase/migrations/20261229000015_disable_guest_anonymous_access.sql',
      ).readAsStringSync();
      expect(migration15Sql, contains('IF public.is_anonymous_user() THEN'));
      expect(migration15Sql, contains('RETURN FALSE;'));
      expect(migration15Sql, contains('AND NOT public.is_anonymous_user()'));
      expect(migration15Sql, isNot(contains('DROP COLUMN')));
      expect(migration15Sql, isNot(contains('DROP TABLE')));
    });
  });
}
