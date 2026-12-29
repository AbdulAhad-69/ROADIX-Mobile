import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/app/theme/app_colors.dart';
import 'package:roadix_mobile/src/app/theme/mechanic_theme.dart';
import 'package:roadix_mobile/src/app/theme/motorist_theme.dart';
import 'package:roadix_mobile/src/core/models/auth_account_context.dart';
import 'package:roadix_mobile/src/core/network/supabase_service.dart';
import 'package:roadix_mobile/src/features/emergency_triage/application/triage_controller.dart';

double _contrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final bright = math.max(l1, l2);
  final dark = math.min(l1, l2);
  return (bright + 0.05) / (dark + 0.05);
}

void main() {
  group('Phase 1 — SupabaseService decoupling from TriageController', () {
    test('supabase_service.dart does not import any feature module', () {
      final source = File('lib/src/core/network/supabase_service.dart')
          .readAsStringSync();
      expect(source, isNot(contains('triage_controller.dart')));
      expect(source, isNot(contains('features/')));
    });

    test('signOut invokes registered callbacks and clears triage draft',
        () async {
      final controller = TriageController();
      controller.selectFault('Flat Tire');
      controller.updateLocation(
        latitude: 23.8759,
        longitude: 90.3795,
        address: 'Uttara Sector 17',
      );

      var customHookCalled = false;
      void customHook() => customHookCalled = true;
      void throwingHook() => throw StateError('simulated cleanup failure');

      SupabaseService.registerSignOutCallback(throwingHook);
      SupabaseService.registerSignOutCallback(customHook);
      addTearDown(() {
        SupabaseService.unregisterSignOutCallback(throwingHook);
        SupabaseService.unregisterSignOutCallback(customHook);
      });

      // Confirm draft is cached before sign-out.
      final beforeSignOut = TriageController();
      beforeSignOut.restoreDraft();
      expect(beforeSignOut.state.selectedFault, 'Flat Tire');
      expect(beforeSignOut.state.pickupAddress, 'Uttara Sector 17');

      await SupabaseService.forTesting().signOut();

      expect(customHookCalled, isTrue);

      // Fresh controller must not restore the cleared pre-signout draft.
      final fresh = TriageController();
      fresh.restoreDraft();
      expect(fresh.state.selectedFault, isNull);
      expect(fresh.state.pickupAddress, isEmpty);
    });
  });

  group('Phase 1 — AuthAccountContext contract', () {
    test('registered active motorist can access mobile experience', () {
      final ctx = AuthAccountContext.fromMap({
        'user_id': 'u-motorist',
        'role': 'motorist',
        'is_active': true,
        'is_anonymous': false,
        'is_nid_verified': false,
      });
      expect(ctx.isMotorist, isTrue);
      expect(ctx.isRegisteredMotorist, isTrue);
      expect(ctx.canAccessMobileExperience, isTrue);
      expect(ctx.rawRole, 'motorist');
    });

    test('anonymous motorist session fails closed (guest login disabled)', () {
      final ctx = AuthAccountContext.fromMap({
        'user_id': 'u-guest',
        'role': 'motorist',
        'is_active': true,
        'is_anonymous': true,
      });
      expect(ctx.isAnonymous, isTrue);
      expect(ctx.isRegisteredMotorist, isFalse);
      expect(ctx.canAccessMobileExperience, isFalse);
      expect(
        ctx.mobileBlockReason,
        AccountAccessBlockReason.anonymousSessionDisabled,
      );
    });

    test('active non-anonymous mechanic with profile state is parsed cleanly',
        () {
      final ctx = AuthAccountContext.fromMap({
        'user_id': 'u-mech',
        'role': 'mechanic',
        'is_active': true,
        'is_anonymous': false,
        'has_mechanic_profile': true,
        'mechanic_verified': true,
        'workshop_name': 'ROADIX Rapid Auto Workshop',
      });
      expect(ctx.isActiveMechanic, isTrue);
      expect(ctx.hasMechanicProfile, isTrue);
      expect(ctx.mechanicVerified, isTrue);
      expect(ctx.workshopName, 'ROADIX Rapid Auto Workshop');
      expect(ctx.canAccessMobileExperience, isTrue);
    });

    test('admin, suspended, revoked, anonymous mechanic, and unknown fail closed',
        () {
      final admin = AuthAccountContext.fromMap({
        'user_id': 'u-admin',
        'role': 'admin',
        'is_active': true,
        'is_anonymous': false,
        'aal': 'aal2',
        'has_verified_totp_factor': true,
      });
      final suspended = AuthAccountContext.fromMap({
        'user_id': 'u-susp',
        'role': 'motorist',
        'is_active': false,
        'is_anonymous': false,
      });
      final revoked = AuthAccountContext.fromMap({
        'user_id': 'u-rev',
        'role': 'mechanic',
        'is_active': true,
        'is_anonymous': false,
        'session_valid': false,
      });
      final anonMechanic = AuthAccountContext.fromMap({
        'user_id': 'u-anon-m',
        'role': 'mechanic',
        'is_active': true,
        'is_anonymous': true,
      });
      final unknown = AuthAccountContext.fromMap({
        'user_id': 'u-unk',
        'role': 'superuser',
        'is_active': true,
      });

      expect(admin.isAdmin, isTrue);
      expect(admin.hasVerifiedTotpFactor, isTrue);
      expect(admin.canAccessMobileExperience, isFalse);
      expect(suspended.canAccessMobileExperience, isFalse);
      expect(revoked.canAccessMobileExperience, isFalse);
      expect(anonMechanic.canAccessMobileExperience, isFalse);
      expect(unknown.isUnknownOrIncomplete, isTrue);
      expect(unknown.canAccessMobileExperience, isFalse);
    });
  });

  group('Phase 1 — MotoristTheme & MechanicTheme SRS contracts', () {
    test('MotoristTheme satisfies SRS §3.3.1 palette & NFR-08 48x48dp targets',
        () {
      final theme = MotoristTheme.light;
      final ext = theme.extension<MotoristThemeExtension>();

      expect(theme.scaffoldBackgroundColor, const Color(0xFFF8FAFC));
      expect(theme.colorScheme.primary, const Color(0xFFDC2626));
      expect(theme.colorScheme.onSurface, const Color(0xFF0F172A));
      expect(ext, isNotNull);
      expect(ext!.minTouchTarget, greaterThanOrEqualTo(48.0));

      final elevatedMin = theme.elevatedButtonTheme.style?.minimumSize
          ?.resolve(const <WidgetState>{});
      final outlinedMin = theme.outlinedButtonTheme.style?.minimumSize
          ?.resolve(const <WidgetState>{});
      final textMin = theme.textButtonTheme.style?.minimumSize
          ?.resolve(const <WidgetState>{});

      expect(elevatedMin?.height, greaterThanOrEqualTo(48.0));
      expect(outlinedMin?.height, greaterThanOrEqualTo(48.0));
      expect(textMin?.height, greaterThanOrEqualTo(48.0));
    });

    test(
        'MechanicTheme satisfies SRS §3.3.1 industrial palette & NFR-09 >=7.0:1 AAA contrast',
        () {
      final theme = MechanicTheme.dark;
      final ext = theme.extension<MechanicThemeExtension>();

      expect(theme.brightness, Brightness.dark);
      expect(theme.scaffoldBackgroundColor, const Color(0xFF1E293B));
      expect(theme.colorScheme.primary, const Color(0xFFD97706));
      expect(theme.colorScheme.outline, const Color(0xFF334155));
      expect(ext, isNotNull);
      expect(ext!.asphaltBackground, const Color(0xFF1E293B));
      expect(ext.steelBorder, const Color(0xFF334155));
      expect(ext.hazardAccent, const Color(0xFFD97706));

      // SRS NFR-09: WCAG AAA >= 7.0:1 against Deep Asphalt (#1E293B)
      expect(
        _contrastRatio(AppColors.industrialTextPrimary, AppColors.asphaltBg),
        greaterThanOrEqualTo(7.0),
      );
      expect(
        _contrastRatio(AppColors.industrialTextSecondary, AppColors.asphaltBg),
        greaterThanOrEqualTo(7.0),
      );
      expect(
        _contrastRatio(AppColors.hazardAmberBright, AppColors.asphaltBg),
        greaterThanOrEqualTo(7.0),
      );
      // Primary button text on bright amber button fill also meets WCAG AAA
      expect(
        _contrastRatio(AppColors.chassisText, AppColors.hazardAmberBright),
        greaterThanOrEqualTo(7.0),
      );
    });
  });
}
