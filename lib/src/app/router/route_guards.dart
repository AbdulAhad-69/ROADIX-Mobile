import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../core/models/auth_account_context.dart';
import 'app_routes.dart';

/// Pure, testable route guard calculator enforcing authentication, account
/// status, guest SOS boundaries, and strict Motorist vs Mechanic isolation.
///
/// Client-side guards provide immediate UX isolation; backend RLS, RPCs,
/// Storage policies, and Edge Functions remain the authoritative boundary.
String? computeAuthRedirect({
  required String currentPath,
  required bool isSignedIn,
  required String? userRole,
  AuthAccountContext? accountContext,
}) {
  if (currentPath == AppRoutes.root) return AppRoutes.splash;

  if (!isSignedIn) {
    return AppRoutes.publicPaths.contains(currentPath) ? null : AppRoutes.login;
  }

  // Canonical server-validated AccountContext path (Phase 2/3).
  if (accountContext != null) {
    // Fail closed for suspended, revoked, admin, anonymous-mechanic, or unknown accounts.
    if (!accountContext.canAccessMobileExperience) {
      if (currentPath == AppRoutes.accountStatus ||
          currentPath == AppRoutes.splash) {
        return null;
      }
      return AppRoutes.accountStatus;
    }

    // Active verified/unverified Mechanic: strictly confined to Mechanic shell.
    if (accountContext.isActiveMechanic) {
      if (currentPath == AppRoutes.splash) return null;
      if (AppRoutes.isMechanicRoute(currentPath)) return null;
      return AppRoutes.mechanic;
    }

    // Anonymous Guest Motorist: allowed emergency SOS & rescue dispatch routes only.
    if (accountContext.isGuestMotorist) {
      if (currentPath == AppRoutes.splash) return null;
      if (currentPath == AppRoutes.login ||
          currentPath == AppRoutes.accountStatus ||
          AppRoutes.isMechanicRoute(currentPath) ||
          AppRoutes.isRegisteredMotoristOnlyRoute(currentPath)) {
        return AppRoutes.home;
      }
      return null;
    }

    // Registered Active Motorist: strictly confined to Motorist shell.
    if (accountContext.isRegisteredMotorist) {
      if (currentPath == AppRoutes.splash) return null;
      if (currentPath == AppRoutes.login ||
          currentPath == AppRoutes.accountStatus ||
          AppRoutes.isMechanicRoute(currentPath)) {
        return AppRoutes.home;
      }
      return null;
    }

    return AppRoutes.accountStatus;
  }

  // Fallback when only lightweight role string is supplied (e.g. during cold
  // start before context finishes hydrating or legacy unit tests).
  final parsedRole = RoadixAccountRole.fromWireValue(userRole);
  if (parsedRole == RoadixAccountRole.admin) {
    return currentPath == AppRoutes.accountStatus ||
            currentPath == AppRoutes.splash
        ? null
        : AppRoutes.accountStatus;
  }

  final isMechanic = parsedRole == RoadixAccountRole.mechanic;
  final targetHome = isMechanic ? AppRoutes.mechanic : AppRoutes.home;

  if (currentPath == AppRoutes.login) return targetHome;

  if (isMechanic && AppRoutes.isMotoristRoute(currentPath)) {
    return AppRoutes.mechanic;
  }

  if (!isMechanic && AppRoutes.isMechanicRoute(currentPath)) {
    return AppRoutes.home;
  }

  return null;
}

/// Navigates cleanly under both [GoRouter] (`RoadixApp`) and isolated widget tests.
void navigateRoot(
  BuildContext context, {
  required String route,
  required Widget fallbackWidget,
}) {
  final router = GoRouter.maybeOf(context);
  if (router != null) {
    router.go(route);
    return;
  }
  Navigator.of(context).pushAndRemoveUntil(
    MaterialPageRoute(builder: (_) => fallbackWidget),
    (_) => false,
  );
}
