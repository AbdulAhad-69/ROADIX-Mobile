import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/models/auth_account_context.dart';
import '../../core/network/supabase_service.dart';
import '../../features/activity/presentation/screens/activity_screen.dart';
import '../../features/auth/presentation/screens/account_status_screen.dart';
import '../../features/auth/presentation/screens/login_screen.dart';
import '../../features/auth/presentation/screens/profile_setup_screen.dart';
import '../../features/auth/presentation/screens/splash_screen.dart';
import '../../features/dispatch/presentation/screens/dispatch_screen.dart';
import '../../features/emergency_triage/application/triage_controller.dart';
import '../../features/emergency_triage/presentation/screens/fault_details_screen.dart';
import '../../features/emergency_triage/presentation/screens/location_confirm_screen.dart';
import '../../features/emergency_triage/presentation/screens/location_permission_screen.dart';
import '../../features/emergency_triage/presentation/screens/vehicle_select_screen.dart';
import '../../features/mechanic/presentation/screens/mechanic_home_screen.dart';
import '../../features/motorist_home/presentation/screens/emergency_home_screen.dart';
import '../../features/motorist_home/presentation/screens/sos_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../shells/mechanic_shell.dart';
import '../shells/motorist_shell.dart';
import 'app_routes.dart';
import 'route_guards.dart';

class _RouterRefreshNotifier extends ChangeNotifier {
  StreamSubscription<AuthState>? _sub;
  AuthAccountContext? _cachedContext;
  String? _cachedUserId;

  _RouterRefreshNotifier() {
    try {
      final current = _safeCurrentUser();
      if (current != null) {
        _cachedUserId = current.id;
        _refreshAccountContext(current.id);
      }
      _sub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
        final uid = data.session?.user.id;
        if (uid == null) {
          _cachedUserId = null;
          _cachedContext = null;
          notifyListeners();
          return;
        }
        final userChanged = uid != _cachedUserId;
        _cachedUserId = uid;
        if (userChanged) {
          _cachedContext = null;
        }
        // Re-validate canonical server account context on sign-in, token refresh, or user updates.
        _refreshAccountContext(uid);
        notifyListeners();
      });
    } catch (_) {}
  }

  AuthAccountContext? get accountContext {
    final user = _safeCurrentUser();
    if (user == null) return null;
    if (_cachedUserId == user.id) return _cachedContext;
    return null;
  }

  String? get currentRole => accountContext?.rawRole;

  User? _safeCurrentUser() {
    try {
      return Supabase.instance.client.auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  Future<void> _refreshAccountContext(String uid) async {
    try {
      final ctx = await SupabaseService().getAccountContext();
      if (_cachedUserId == uid && ctx != _cachedContext) {
        _cachedContext = ctx;
        notifyListeners();
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

/// Global [GoRouter] provider with real Supabase session, canonical
/// `get_my_account_context()` validation, and strict Motorist vs Mechanic
/// role-shell isolation.
final appRouterProvider = Provider<GoRouter>((ref) {
  final refreshNotifier = _RouterRefreshNotifier();
  ref.onDispose(refreshNotifier.dispose);

  return GoRouter(
    initialLocation: AppRoutes.splash,
    debugLogDiagnostics: false,
    refreshListenable: refreshNotifier,
    redirect: (context, state) {
      User? user;
      try {
        user = Supabase.instance.client.auth.currentUser;
      } catch (_) {}
      return computeAuthRedirect(
        currentPath: state.uri.path,
        isSignedIn: user != null,
        userRole: refreshNotifier.currentRole,
        accountContext: refreshNotifier.accountContext,
      );
    },
    routes: [
      GoRoute(
        path: AppRoutes.root,
        redirect: (_, _) => AppRoutes.splash,
      ),
      GoRoute(
        path: AppRoutes.splash,
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: AppRoutes.accountStatus,
        builder: (context, state) => AccountStatusScreen(
          accountContext:
              (state.extra as AuthAccountContext?) ?? refreshNotifier.accountContext,
        ),
      ),
      GoRoute(
        path: AppRoutes.paymentCallback,
        redirect: (_, _) => AppRoutes.home,
      ),

      // Dedicated Motorist Application Shell (Porcelain / Crimson emergency theme)
      ShellRoute(
        builder: (context, state, child) => MotoristShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.profileSetup,
            builder: (context, state) {
              final phone = (state.extra as String?) ??
                  state.uri.queryParameters['phone'] ??
                  '';
              return ProfileSetupScreen(phoneNumber: phone);
            },
          ),
          GoRoute(
            path: AppRoutes.home,
            builder: (context, state) => const EmergencyHomeScreen(),
          ),
          GoRoute(
            path: AppRoutes.locationPermission,
            builder: (context, state) {
              final fault = (state.extra as String?) ??
                  state.uri.queryParameters['fault'] ??
                  'General Breakdown';
              return LocationPermissionScreen(selectedFault: fault);
            },
          ),
          GoRoute(
            path: AppRoutes.locationConfirm,
            builder: (context, state) {
              final triage = ref.read(triageControllerProvider);
              final fault = (state.extra as String?) ??
                  state.uri.queryParameters['fault'] ??
                  triage.selectedFault ??
                  'General Breakdown';
              final lat =
                  double.tryParse(state.uri.queryParameters['lat'] ?? '') ??
                      triage.latitude;
              final lng =
                  double.tryParse(state.uri.queryParameters['lng'] ?? '') ??
                      triage.longitude;
              return LocationConfirmScreen(
                selectedFault: fault,
                initialLat: lat,
                initialLng: lng,
              );
            },
          ),
          GoRoute(
            path: AppRoutes.vehicleSelect,
            builder: (context, state) {
              final triage = ref.read(triageControllerProvider);
              final fault = (state.extra as String?) ??
                  state.uri.queryParameters['fault'] ??
                  triage.selectedFault ??
                  'General Breakdown';
              final lat =
                  double.tryParse(state.uri.queryParameters['lat'] ?? '') ??
                      triage.latitude;
              final lng =
                  double.tryParse(state.uri.queryParameters['lng'] ?? '') ??
                      triage.longitude;
              final address = state.uri.queryParameters['address'] ??
                  (triage.pickupAddress.isNotEmpty
                      ? triage.pickupAddress
                      : 'Dhaka Region • Roadside Position');
              return VehicleSelectScreen(
                selectedFault: fault,
                breakdownLat: lat,
                breakdownLng: lng,
                breakdownAddress: address,
              );
            },
          ),
          GoRoute(
            path: AppRoutes.faultDetails,
            builder: (context, state) {
              final triage = ref.read(triageControllerProvider);
              final fault = state.uri.queryParameters['fault'] ??
                  triage.selectedFault ??
                  'General Breakdown';
              final rawVehicle = state.uri.queryParameters['vehicle'] ??
                  triage.vehicleType ??
                  'Passenger Car';
              final vehicle = VehicleSelectScreen.mapUiCategoryToSrs(rawVehicle);
              final plate = state.uri.queryParameters['plate'] ??
                  triage.licensePlate ??
                  'DHAKA-METRO';
              final lat =
                  double.tryParse(state.uri.queryParameters['lat'] ?? '') ??
                      triage.latitude;
              final lng =
                  double.tryParse(state.uri.queryParameters['lng'] ?? '') ??
                      triage.longitude;
              final address = state.uri.queryParameters['address'] ??
                  (triage.pickupAddress.isNotEmpty
                      ? triage.pickupAddress
                      : 'Dhaka Region • Roadside Position');
              return FaultDetailsScreen(
                selectedFault: fault,
                vehicleType: vehicle,
                licensePlate: plate,
                breakdownLat: lat,
                breakdownLng: lng,
                breakdownAddress: address,
              );
            },
          ),
          GoRoute(
            path: AppRoutes.dispatch,
            builder: (context, state) {
              final triage = ref.read(triageControllerProvider);
              final fault = state.uri.queryParameters['fault'] ??
                  triage.selectedFault ??
                  'General Breakdown';
              final rawVehicle = state.uri.queryParameters['vehicle'] ??
                  triage.vehicleType ??
                  'Passenger Car';
              final vehicle = VehicleSelectScreen.mapUiCategoryToSrs(rawVehicle);
              final plate = state.uri.queryParameters['plate'] ??
                  triage.licensePlate ??
                  'DHAKA-METRO';
              final isHighPriority =
                  state.uri.queryParameters['priority'] != null
                      ? state.uri.queryParameters['priority'] == 'true'
                      : triage.isHighPriority;
              final lat =
                  double.tryParse(state.uri.queryParameters['lat'] ?? '') ??
                      triage.latitude;
              final lng =
                  double.tryParse(state.uri.queryParameters['lng'] ?? '') ??
                      triage.longitude;
              final address = state.uri.queryParameters['address'] ??
                  (triage.pickupAddress.isNotEmpty
                      ? triage.pickupAddress
                      : 'Dhaka Region • Roadside Position');
              final notes = state.uri.queryParameters['notes'] ?? triage.notes;
              final requestId = state.uri.queryParameters['requestId'] ??
                  triage.activeRequestId;
              return DispatchScreen(
                selectedFault: fault,
                vehicleType: vehicle,
                licensePlate: plate,
                symptoms: triage.symptoms,
                isHighPriority: isHighPriority,
                breakdownLat: lat,
                breakdownLng: lng,
                breakdownAddress: address,
                diagnosticNotes: notes,
                existingRequestId: requestId,
              );
            },
          ),
          GoRoute(
            path: AppRoutes.activity,
            builder: (context, state) => const ActivityScreen(),
          ),
          GoRoute(
            path: AppRoutes.profile,
            builder: (context, state) => const ProfileScreen(),
          ),
          GoRoute(
            path: AppRoutes.sos,
            builder: (context, state) => const SosScreen(),
          ),
        ],
      ),

      // Dedicated Mechanic Application Shell (Deep Asphalt / Hazard Amber theme)
      ShellRoute(
        builder: (context, state, child) => MechanicShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.mechanic,
            builder: (context, state) => const MechanicHomeScreen(),
          ),
        ],
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(
        child: Text('Route not found: ${state.uri.path}'),
      ),
    ),
  );
});
