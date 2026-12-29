import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/app/router/app_routes.dart';
import 'package:roadix_mobile/src/app/router/route_guards.dart';
import 'package:roadix_mobile/src/app/shells/mechanic_shell.dart';
import 'package:roadix_mobile/src/app/shells/motorist_shell.dart';
import 'package:roadix_mobile/src/app/theme/mechanic_theme.dart';
import 'package:roadix_mobile/src/app/theme/motorist_theme.dart';
import 'package:roadix_mobile/src/core/models/auth_account_context.dart';
import 'package:roadix_mobile/src/features/auth/presentation/screens/account_status_screen.dart';
import 'package:roadix_mobile/src/features/auth/presentation/screens/login_screen.dart';
import '../e2e/helpers/test_app_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await E2ETestHarness.initializeAppEnvironment();
  });

  group('Phase 3 — Canonical AuthAccountContext & Block Reasons', () {
    test('parses get_my_account_context payload and computes mobileBlockReason', () {
      final motorist = AuthAccountContext.fromMap({
        'user_id': 'u-mot-1',
        'role': 'motorist',
        'is_active': true,
        'session_valid': true,
        'is_anonymous': false,
        'is_nid_verified': false,
      });
      expect(motorist.canAccessMobileExperience, isTrue);
      expect(motorist.mobileBlockReason, AccountAccessBlockReason.none);

      final suspended = AuthAccountContext.fromMap({
        'user_id': 'u-mot-2',
        'role': 'motorist',
        'is_active': false,
        'session_valid': false,
        'is_anonymous': false,
      });
      expect(suspended.canAccessMobileExperience, isFalse);
      expect(suspended.mobileBlockReason, AccountAccessBlockReason.suspended);

      final revoked = AuthAccountContext.fromMap({
        'user_id': 'u-mech-1',
        'role': 'mechanic',
        'is_active': true,
        'session_valid': false,
        'is_anonymous': false,
      });
      expect(revoked.canAccessMobileExperience, isFalse);
      expect(revoked.mobileBlockReason, AccountAccessBlockReason.sessionRevoked);

      final admin = AuthAccountContext.fromMap({
        'user_id': 'u-admin-1',
        'role': 'admin',
        'is_active': true,
        'session_valid': true,
        'is_anonymous': false,
        'has_verified_totp_factor': true,
        'is_admin_mfa': true,
      });
      expect(admin.isAdminMfa, isTrue);
      expect(admin.canAccessMobileExperience, isFalse);
      expect(admin.mobileBlockReason, AccountAccessBlockReason.adminWebOnly);

      final unknown = AuthAccountContext.fromMap({
        'user_id': 'u-bad-1',
        'role': null,
        'is_active': false,
        'session_valid': false,
      });
      expect(unknown.canAccessMobileExperience, isFalse);
      expect(
        unknown.mobileBlockReason,
        AccountAccessBlockReason.unknownOrIncomplete,
      );

      final anonMotorist = AuthAccountContext.fromMap({
        'user_id': 'u-anon-mot',
        'role': 'motorist',
        'is_active': true,
        'session_valid': true,
        'is_anonymous': true,
      });
      expect(anonMotorist.canAccessMobileExperience, isFalse);
      expect(
        anonMotorist.mobileBlockReason,
        AccountAccessBlockReason.anonymousSessionDisabled,
      );
    });
  });

  group('Phase 3 — Strict Role Isolation & Status Route Guards (Guest Disabled)', () {
    const activeMotorist = AuthAccountContext(
      userId: 'mot-1',
      role: RoadixAccountRole.motorist,
      isActive: true,
      isAnonymous: false,
      sessionValid: true,
    );

    const guestMotorist = AuthAccountContext(
      userId: 'guest-1',
      role: RoadixAccountRole.motorist,
      isActive: true,
      isAnonymous: true,
      sessionValid: true,
    );

    const activeMechanic = AuthAccountContext(
      userId: 'mech-1',
      role: RoadixAccountRole.mechanic,
      isActive: true,
      isAnonymous: false,
      hasMechanicProfile: true,
      mechanicVerified: true,
      sessionValid: true,
    );

    const suspendedMotorist = AuthAccountContext(
      userId: 'mot-2',
      role: RoadixAccountRole.motorist,
      isActive: false,
      isAnonymous: false,
      sessionValid: false,
    );

    const revokedMechanic = AuthAccountContext(
      userId: 'mech-2',
      role: RoadixAccountRole.mechanic,
      isActive: true,
      isAnonymous: false,
      sessionValid: false,
    );

    const adminAccount = AuthAccountContext(
      userId: 'admin-1',
      role: RoadixAccountRole.admin,
      isActive: true,
      isAnonymous: false,
      isAdminMfa: true,
      sessionValid: true,
    );

    const unknownAccount = AuthAccountContext(
      userId: 'unk-1',
      role: RoadixAccountRole.unknown,
      isActive: false,
      isAnonymous: false,
      sessionValid: false,
    );

    test('Registered Motorist can access Motorist routes and is blocked from Mechanic routes', () {
      for (final path in AppRoutes.motoristPaths) {
        expect(
          computeAuthRedirect(
            currentPath: path,
            isSignedIn: true,
            userRole: 'motorist',
            accountContext: activeMotorist,
          ),
          isNull,
          reason: 'Registered motorist should access $path',
        );
      }
      expect(
        computeAuthRedirect(
          currentPath: AppRoutes.mechanic,
          isSignedIn: true,
          userRole: 'motorist',
          accountContext: activeMotorist,
        ),
        equals(AppRoutes.home),
      );
    });

    test('Active Mechanic is confined to Mechanic routes and blocked from ALL Motorist routes', () {
      expect(
        computeAuthRedirect(
          currentPath: AppRoutes.mechanic,
          isSignedIn: true,
          userRole: 'mechanic',
          accountContext: activeMechanic,
        ),
        isNull,
      );
      for (final path in AppRoutes.motoristPaths) {
        expect(
          computeAuthRedirect(
            currentPath: path,
            isSignedIn: true,
            userRole: 'mechanic',
            accountContext: activeMechanic,
          ),
          equals(AppRoutes.mechanic),
          reason: 'Mechanic must not access Motorist route $path',
        );
      }
    });

    test('Anonymous sessions fail closed to /account-status on ALL mobile routes', () {
      for (final path in [
        ...AppRoutes.motoristPaths,
        AppRoutes.mechanic,
        AppRoutes.login,
      ]) {
        expect(
          computeAuthRedirect(
            currentPath: path,
            isSignedIn: true,
            userRole: 'motorist',
            accountContext: guestMotorist,
          ),
          equals(AppRoutes.accountStatus),
          reason: 'Anonymous session must be blocked from $path',
        );
      }
      expect(
        computeAuthRedirect(
          currentPath: AppRoutes.accountStatus,
          isSignedIn: true,
          userRole: 'motorist',
          accountContext: guestMotorist,
        ),
        isNull,
      );
    });

    test('Suspended, revoked, admin, and unknown accounts fail closed to /account-status', () {
      for (final ctx in [
        suspendedMotorist,
        revokedMechanic,
        adminAccount,
        unknownAccount,
      ]) {
        for (final target in [AppRoutes.home, AppRoutes.mechanic, AppRoutes.sos]) {
          expect(
            computeAuthRedirect(
              currentPath: target,
              isSignedIn: true,
              userRole: ctx.rawRole,
              accountContext: ctx,
            ),
            equals(AppRoutes.accountStatus),
            reason: 'Account ${ctx.userId} must be blocked from $target',
          );
        }
        expect(
          computeAuthRedirect(
            currentPath: AppRoutes.accountStatus,
            isSignedIn: true,
            userRole: ctx.rawRole,
            accountContext: ctx,
          ),
          isNull,
        );
      }
    });
  });

  group('Phase 3 — Shells, AccountStatusScreen & Role-Selection LoginScreen', () {
    testWidgets('MotoristShell and MechanicShell inject distinct role themes', (tester) async {
      ThemeData? motoristCaptured;
      ThemeData? mechanicCaptured;

      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              MotoristShell(
                child: Builder(
                  builder: (ctx) {
                    motoristCaptured = Theme.of(ctx);
                    return const SizedBox.shrink();
                  },
                ),
              ),
              MechanicShell(
                child: Builder(
                  builder: (ctx) {
                    mechanicCaptured = Theme.of(ctx);
                    return const SizedBox.shrink();
                  },
                ),
              ),
            ],
          ),
        ),
      );

      expect(motoristCaptured?.brightness, Brightness.light);
      expect(motoristCaptured?.extension<MotoristThemeExtension>(), isNotNull);
      expect(motoristCaptured?.extension<MechanicThemeExtension>(), isNull);
      expect(mechanicCaptured?.extension<MechanicThemeExtension>(), isNotNull);
      expect(mechanicCaptured?.extension<MotoristThemeExtension>(), isNull);
      expect(MechanicTheme.dark.brightness, Brightness.dark);
    });

    testWidgets('AccountStatusScreen renders suspended, revoked, and admin-web-only states cleanly', (tester) async {
      var signedOut = false;

      await tester.pumpWidget(
        MaterialApp(
          home: AccountStatusScreen(
            accountContext: const AuthAccountContext(
              userId: 'u-1',
              role: RoadixAccountRole.motorist,
              isActive: false,
              isAnonymous: false,
              sessionValid: false,
            ),
            onSignOut: () async {
              signedOut = true;
            },
          ),
        ),
      );
      expect(find.text('Account Suspended'), findsOneWidget);
      expect(find.byKey(const Key('account_status_retry_btn')), findsNothing);
      await tester.tap(find.byKey(const Key('account_status_signout_btn')));
      await tester.pumpAndSettle();
      expect(signedOut, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: const AccountStatusScreen(
            accountContext: AuthAccountContext(
              userId: 'u-admin',
              role: RoadixAccountRole.admin,
              isActive: true,
              isAnonymous: false,
              sessionValid: true,
            ),
          ),
        ),
      );
      expect(find.text('Use ROADIX Admin Web Portal'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: const AccountStatusScreen(
            accountContext: AuthAccountContext(
              userId: 'u-rev',
              role: RoadixAccountRole.mechanic,
              isActive: true,
              isAnonymous: false,
              sessionValid: false,
            ),
          ),
        ),
      );
      expect(find.text('Session Expired or Revoked'), findsOneWidget);
      expect(find.text('SIGN IN AGAIN'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: const AccountStatusScreen(
            accountContext: AuthAccountContext(
              userId: 'u-anon',
              role: RoadixAccountRole.motorist,
              isActive: true,
              isAnonymous: true,
              sessionValid: false,
            ),
          ),
        ),
      );
      expect(find.text('Guest Access Disabled'), findsOneWidget);
      expect(find.byKey(const Key('account_status_retry_btn')), findsNothing);
    });

    testWidgets('LoginScreen offers Motorist/Mechanic role choice, hides Google on Mechanic signup, omits Admin and Guest login', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: LoginScreen()),
      );
      await tester.pump();

      // Guest login removed; registered auth flows preserved
      expect(find.byKey(const Key('guest_access_btn')), findsNothing);
      expect(find.text('Continue as Guest'), findsNothing);
      expect(find.byKey(const Key('google_signin_btn')), findsOneWidget);

      // Switch to Sign Up mode
      await tester.ensureVisible(find.text('Need a new account? Sign Up'));
      await tester.tap(find.text('Need a new account? Sign Up'));
      await tester.pump();

      expect(find.byKey(const Key('signup_role_motorist')), findsOneWidget);
      expect(find.byKey(const Key('signup_role_technician')), findsOneWidget);
      expect(find.text('Choose your account role (one role per account)'), findsOneWidget);
      expect(find.text('Create Motorist Account'), findsOneWidget);
      expect(find.textContaining('Admin'), findsNothing);
      expect(find.byKey(const Key('google_signin_btn')), findsOneWidget);

      // Select Mechanic role -> Google OAuth button hidden, email/password guidance shown
      await tester.tap(find.byKey(const Key('signup_role_technician')));
      await tester.pump();

      expect(find.text('Create Technician Account'), findsOneWidget);
      expect(find.byKey(const Key('signup_role_guidance')), findsOneWidget);
      expect(find.byKey(const Key('google_signin_btn')), findsNothing);
    });
  });

  group('Phase 3 — Admin Web Auth & MFA Security Contracts', () {
    test('admin-web uses backend get_my_account_context + is_admin_mfa + TOTP MFA with zero service_role or public signup', () {
      final srcDir = Directory('admin-web/src');
      expect(srcDir.existsSync(), isTrue);

      final tsFiles = srcDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.ts') || f.path.endsWith('.tsx'))
          .toList();
      expect(tsFiles, isNotEmpty);

      final combined = tsFiles.map((f) => f.readAsStringSync()).join('\n');
      expect(combined, isNot(contains('service_role')));
      expect(combined, isNot(contains('SUPABASE_SERVICE_ROLE_KEY')));
      expect(combined, isNot(contains('.auth.signUp(')));
      expect(combined, contains("rpc('get_my_account_context')"));
      expect(combined, contains("rpc('is_admin_mfa')"));
      expect(combined, contains('auth.mfa.enroll('));
      expect(combined, contains('auth.mfa.challenge('));
      expect(combined, contains('auth.mfa.verify('));
    });
  });
}
