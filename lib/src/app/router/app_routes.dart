/// Centralized route paths and role-scoped access sets for ROADIX.
abstract class AppRoutes {
  static const String root = '/';
  static const String splash = '/splash';
  static const String login = '/login';
  static const String accountStatus = '/account-status';
  static const String paymentCallback = '/payment-callback';
  static const String profileSetup = '/profile-setup';
  static const String home = '/home';
  static const String locationPermission = '/location-permission';
  static const String locationConfirm = '/location-confirm';
  static const String vehicleSelect = '/vehicle-select';
  static const String faultDetails = '/fault-details';
  static const String dispatch = '/dispatch';
  static const String activity = '/activity';
  static const String profile = '/profile';
  static const String sos = '/sos';
  static const String mechanic = '/mechanic';

  /// Only boot, login, and payment callback routes are reachable unauthenticated.
  static const Set<String> publicPaths = {
    root,
    splash,
    login,
    paymentCallback,
  };

  /// Complete Motorist route group (registered motorists only; never reachable
  /// by anonymous sessions, Mechanics, or Admins).
  static const Set<String> motoristPaths = {
    home,
    sos,
    locationPermission,
    locationConfirm,
    vehicleSelect,
    faultDetails,
    dispatch,
    activity,
    profile,
    profileSetup,
  };

  /// Complete Mechanic route group (never reachable by Motorists or Admins).
  static const Set<String> mechanicPaths = {
    mechanic,
  };

  static bool isMechanicRoute(String path) =>
      mechanicPaths.contains(path) || path.startsWith('$mechanic/');

  static bool isMotoristRoute(String path) => motoristPaths.contains(path);
}
