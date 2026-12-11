import 'package:flutter/foundation.dart';

/// Authoritative server-assigned role mirrored in client UI state.
///
/// Client code MUST treat this value strictly as a UI-routing representation
/// of backend state (`public.profiles.role`). Authorization is always enforced
/// server-side by PostgreSQL RLS, RPCs, Storage policies, and Edge Functions.
enum RoadixAccountRole {
  motorist,
  mechanic,
  admin,
  unknown;

  static RoadixAccountRole fromWireValue(String? raw) {
    switch (raw?.trim().toLowerCase()) {
      case 'motorist':
        return RoadixAccountRole.motorist;
      case 'mechanic':
      case 'technician':
        return RoadixAccountRole.mechanic;
      case 'admin':
        return RoadixAccountRole.admin;
      default:
        return RoadixAccountRole.unknown;
    }
  }

  String? get wireValue {
    switch (this) {
      case RoadixAccountRole.motorist:
        return 'motorist';
      case RoadixAccountRole.mechanic:
        return 'mechanic';
      case RoadixAccountRole.admin:
        return 'admin';
      case RoadixAccountRole.unknown:
        return null;
    }
  }
}

/// Deterministic reason why an authenticated account cannot enter either
/// mobile experience (Motorist or Mechanic).
enum AccountAccessBlockReason {
  none,
  suspended,
  sessionRevoked,
  adminWebOnly,
  anonymousMechanicForbidden,
  unknownOrIncomplete,
}

/// Typed representation of the authenticated account's server-validated state
/// returned by the Phase 2 `public.get_my_account_context()` RPC.
///
/// Used by route guards and role shells to keep Motorist and Mechanic
/// experiences isolated and fail closed for admin, suspended, revoked, or
/// incomplete accounts. Never treated as an authorization boundary.
@immutable
class AuthAccountContext {
  const AuthAccountContext({
    required this.userId,
    required this.role,
    required this.isActive,
    required this.isAnonymous,
    this.isNidVerified = false,
    this.hasMechanicProfile = false,
    this.mechanicVerified = false,
    this.workshopName,
    this.aal,
    this.hasVerifiedTotpFactor,
    this.isAdminMfa = false,
    this.sessionValid = true,
  });

  final String userId;
  final RoadixAccountRole role;
  final bool isActive;
  final bool isAnonymous;
  final bool isNidVerified;
  final bool hasMechanicProfile;
  final bool mechanicVerified;
  final String? workshopName;
  final String? aal;
  final bool? hasVerifiedTotpFactor;
  final bool isAdminMfa;
  final bool sessionValid;

  bool get isMotorist => role == RoadixAccountRole.motorist;
  bool get isMechanic => role == RoadixAccountRole.mechanic;
  bool get isAdmin => role == RoadixAccountRole.admin;
  bool get isUnknownOrIncomplete =>
      userId.isEmpty || role == RoadixAccountRole.unknown;

  bool get isGuestMotorist =>
      isMotorist && isAnonymous && isActive && sessionValid;
  bool get isRegisteredMotorist =>
      isMotorist && !isAnonymous && isActive && sessionValid;
  bool get isActiveMechanic =>
      isMechanic && !isAnonymous && isActive && sessionValid;

  /// True only when the account is permitted to enter one of the two mobile
  /// shells (Motorist or Mechanic). Admins, suspended/revoked sessions,
  /// anonymous mechanics, and unknown roles always evaluate to `false`.
  bool get canAccessMobileExperience =>
      isGuestMotorist || isRegisteredMotorist || isActiveMechanic;

  /// Explains why mobile access is blocked, or [AccountAccessBlockReason.none]
  /// when access to Motorist or Mechanic shell is permitted.
  AccountAccessBlockReason get mobileBlockReason {
    if (isAdmin) return AccountAccessBlockReason.adminWebOnly;
    if (isUnknownOrIncomplete) {
      return AccountAccessBlockReason.unknownOrIncomplete;
    }
    if (!isActive) return AccountAccessBlockReason.suspended;
    if (!sessionValid) return AccountAccessBlockReason.sessionRevoked;
    if (isMechanic && isAnonymous) {
      return AccountAccessBlockReason.anonymousMechanicForbidden;
    }
    return AccountAccessBlockReason.none;
  }

  String? get rawRole => role.wireValue;

  /// Parses the JSON payload returned by `public.get_my_account_context()`.
  factory AuthAccountContext.fromMap(Map<String, dynamic> map) {
    final rawId = (map['user_id'] ?? map['id'] ?? '').toString().trim();
    final rawRole = map['role']?.toString();
    final isActive = map['is_active'] is bool ? map['is_active'] as bool : false;
    final isAnonymous =
        map['is_anonymous'] is bool ? map['is_anonymous'] as bool : false;
    final sessionValid =
        map['session_valid'] is bool ? map['session_valid'] as bool : true;

    return AuthAccountContext(
      userId: rawId,
      role: RoadixAccountRole.fromWireValue(rawRole),
      isActive: isActive,
      isAnonymous: isAnonymous,
      isNidVerified: map['is_nid_verified'] == true,
      hasMechanicProfile: map['has_mechanic_profile'] == true,
      mechanicVerified: map['mechanic_verified'] == true,
      workshopName: map['workshop_name']?.toString(),
      aal: map['aal']?.toString(),
      hasVerifiedTotpFactor: map['has_verified_totp_factor'] is bool
          ? map['has_verified_totp_factor'] as bool
          : null,
      isAdminMfa: map['is_admin_mfa'] == true,
      sessionValid: sessionValid,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is AuthAccountContext &&
        other.userId == userId &&
        other.role == role &&
        other.isActive == isActive &&
        other.isAnonymous == isAnonymous &&
        other.isNidVerified == isNidVerified &&
        other.hasMechanicProfile == hasMechanicProfile &&
        other.mechanicVerified == mechanicVerified &&
        other.workshopName == workshopName &&
        other.aal == aal &&
        other.hasVerifiedTotpFactor == hasVerifiedTotpFactor &&
        other.isAdminMfa == isAdminMfa &&
        other.sessionValid == sessionValid;
  }

  @override
  int get hashCode => Object.hash(
        userId,
        role,
        isActive,
        isAnonymous,
        isNidVerified,
        hasMechanicProfile,
        mechanicVerified,
        workshopName,
        aal,
        hasVerifiedTotpFactor,
        isAdminMfa,
        sessionValid,
      );
}
