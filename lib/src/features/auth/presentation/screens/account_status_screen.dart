import 'package:flutter/material.dart';
import '../../../../app/router/app_routes.dart';
import '../../../../app/router/route_guards.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/models/auth_account_context.dart';
import '../../../../core/network/supabase_service.dart';
import 'login_screen.dart';

/// Fail-closed landing screen for authenticated accounts that are not permitted
/// to enter either mobile experience:
/// - Suspended/deactivated accounts (`is_active = false`)
/// - Revoked or expired sessions (`session_valid = false`)
/// - Administrators (`role = admin`, who must use the independent Admin Website)
/// - Anonymous guest sessions (disabled; must sign in with a registered account)
/// - Unknown, incomplete, or improperly provisioned accounts
class AccountStatusScreen extends StatefulWidget {
  const AccountStatusScreen({
    super.key,
    this.accountContext,
    this.onRetry,
    this.onSignOut,
  });

  final AuthAccountContext? accountContext;
  final Future<void> Function()? onRetry;
  final Future<void> Function()? onSignOut;

  @override
  State<AccountStatusScreen> createState() => _AccountStatusScreenState();
}

class _AccountStatusScreenState extends State<AccountStatusScreen> {
  AuthAccountContext? _context;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _context = widget.accountContext;
    if (_context == null) {
      _loadContext();
    }
  }

  @override
  void didUpdateWidget(covariant AccountStatusScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.accountContext != oldWidget.accountContext) {
      _context = widget.accountContext;
    }
  }

  Future<void> _loadContext() async {
    setState(() => _isBusy = true);
    try {
      final ctx = await SupabaseService().getAccountContext();
      if (!mounted) return;
      setState(() => _context = ctx);
      if (ctx != null && ctx.canAccessMobileExperience) {
        final target = ctx.isActiveMechanic ? AppRoutes.mechanic : AppRoutes.home;
        navigateRoot(context, route: target, fallbackWidget: const LoginScreen());
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleSignOut() async {
    if (_isBusy) return;
    setState(() => _isBusy = true);
    try {
      if (widget.onSignOut != null) {
        await widget.onSignOut!();
      } else {
        await SupabaseService().signOut();
      }
      if (!mounted) return;
      navigateRoot(
        context,
        route: AppRoutes.login,
        fallbackWidget: const LoginScreen(),
      );
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleRetry() async {
    if (_isBusy) return;
    if (widget.onRetry != null) {
      setState(() => _isBusy = true);
      try {
        await widget.onRetry!();
      } finally {
        if (mounted) setState(() => _isBusy = false);
      }
      return;
    }
    await _loadContext();
  }

  @override
  Widget build(BuildContext context) {
    final reason = _context?.mobileBlockReason ??
        AccountAccessBlockReason.unknownOrIncomplete;

    final (IconData icon, Color accent, String title, String message, bool canRetry) =
        switch (reason) {
      AccountAccessBlockReason.suspended => (
          Icons.block_rounded,
          AppColors.caliperCrimson,
          'Account Suspended',
          'Your ROADIX account has been deactivated by Operations. Active dispatch and workshop features are disabled. Contact ROADIX Support if you believe this is an error.',
          false,
        ),
      AccountAccessBlockReason.sessionRevoked => (
          Icons.lock_clock_rounded,
          AppColors.hazardAmber,
          'Session Expired or Revoked',
          'Your current session is no longer valid and has been terminated for account security. Please sign in again to continue.',
          false,
        ),
      AccountAccessBlockReason.adminWebOnly => (
          Icons.admin_panel_settings_rounded,
          AppColors.chassisText,
          'Use ROADIX Admin Web Portal',
          'Administrator accounts cannot access the Motorist or Mechanic mobile app. Sign in to the dedicated ROADIX Administration website with MFA verification.',
          false,
        ),
      AccountAccessBlockReason.anonymousSessionDisabled => (
          Icons.no_accounts_rounded,
          AppColors.caliperCrimson,
          'Guest Access Disabled',
          'Anonymous guest sessions are disabled. Please sign out and sign in with a registered Motorist or Mechanic account using Email or Google.',
          false,
        ),
      AccountAccessBlockReason.unknownOrIncomplete ||
      AccountAccessBlockReason.none => (
          Icons.warning_amber_rounded,
          AppColors.hazardAmber,
          'Account Verification Required',
          'We could not verify an active Motorist or Mechanic profile for this session. Retry checking your account status or sign out and sign in again.',
          true,
        ),
    };

    return Scaffold(
      key: const Key('account_status_screen'),
      backgroundColor: AppColors.porcelainBg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: AppColors.slateBorder),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 64,
                        height: 64,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(icon, color: accent, size: 32),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.chassisText,
                        fontSize: 20,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      message,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.slateMuted,
                        fontSize: 13.5,
                        height: 1.5,
                      ),
                    ),
                    const SizedBox(height: 24),
                    if (canRetry) ...[
                      SizedBox(
                        height: 48,
                        child: OutlinedButton.icon(
                          key: const Key('account_status_retry_btn'),
                          onPressed: _isBusy ? null : _handleRetry,
                          icon: const Icon(Icons.refresh),
                          label: const Text('RETRY ACCOUNT CHECK'),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        key: const Key('account_status_signout_btn'),
                        onPressed: _isBusy ? null : _handleSignOut,
                        icon: _isBusy
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Icon(Icons.logout_rounded),
                        label: Text(
                          reason == AccountAccessBlockReason.sessionRevoked
                              ? 'SIGN IN AGAIN'
                              : 'SIGN OUT',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
