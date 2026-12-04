import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'app_routes.dart';

/// Pure, testable route guard calculator enforcing authentication and server-backed
/// role isolation across Motorist and Mechanic flows.
String? computeAuthRedirect({
  required String currentPath,
  required bool isSignedIn,
  required String? userRole,
}) {
  if (currentPath == AppRoutes.root) return AppRoutes.splash;

  if (!isSignedIn) {
    return AppRoutes.publicPaths.contains(currentPath) ? null : AppRoutes.login;
  }

  // Wait on splash or resolve post-login destination only once server role is loaded
  // when already authenticated; default non-mechanic authenticated users to motorist home.
  final isMechanic = userRole == 'mechanic';
  final targetHome = isMechanic ? AppRoutes.mechanic : AppRoutes.home;

  if (currentPath == AppRoutes.login) return targetHome;

  if (currentPath == AppRoutes.mechanic && !isMechanic) {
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
