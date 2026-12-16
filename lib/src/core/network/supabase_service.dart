import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../app/config/app_config.dart';
import '../models/auth_account_context.dart';
import '../services/cloudinary_service.dart';
import '../utils/geometry_utils.dart';
import '../utils/phone_utils.dart';

/// Authoritative Supabase data & auth gateway for ROADIX.
/// All queries and mutations bind strictly to the authenticated `auth.uid()`
/// and enforce client-side defense-in-depth alongside server-side PostgreSQL RLS.
class SupabaseService {
  static final SupabaseService _instance = SupabaseService._internal();
  factory SupabaseService() => _instance;
  SupabaseService._internal();

  @visibleForTesting
  SupabaseService.forTesting();

  SupabaseClient get client => Supabase.instance.client;
  GoTrueClient get _auth => client.auth;

  User? get currentUser {
    try {
      return _auth.currentUser;
    } catch (_) {
      return null;
    }
  }

  Session? get currentSession {
    try {
      return _auth.currentSession;
    } catch (_) {
      return null;
    }
  }

  String? get currentUserId => currentUser?.id;
  String get currentProfileId => currentUser?.id ?? '';
  bool get isAuthenticated => currentUser != null;
  bool get isAnonymous => currentUser?.isAnonymous ?? false;

  String _requireUserId([String action = 'perform this action']) {
    final uid = currentProfileId;
    if (uid.isEmpty) {
      throw StateError('Authentication required to $action.');
    }
    return uid;
  }

  // ==========================================
  // 1. AUTHENTICATION (EMAIL, GOOGLE OAUTH, GUEST ANON)
  // ==========================================

  Future<AuthResponse> signInWithEmail({
    required String email,
    required String password,
  }) async {
    return await _auth.signInWithPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<AuthResponse> signUpWithEmail({
    required String email,
    required String password,
    String? fullName,
    String role = 'motorist',
  }) async {
    final safeRole = role == 'mechanic' ? 'mechanic' : 'motorist';
    return await _auth.signUp(
      email: email.trim(),
      password: password,
      data: {
        if (fullName != null && fullName.trim().isNotEmpty)
          'full_name': fullName.trim(),
        'role': safeRole,
      },
    );
  }

  /// Creates a real ephemeral Supabase Anonymous Auth session (`auth.uid()`).
  Future<AuthResponse> signInAnonymously() async {
    return await _auth.signInAnonymously();
  }

  /// Launches Google OAuth via Supabase Auth PKCE browser redirect flow.
  Future<bool> signInWithGoogle() async {
    return await _auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: kIsWeb ? null : AppConfig.oauthRedirectUrl,
      authScreenLaunchMode: LaunchMode.externalApplication,
    );
  }

  Future<bool> signInWithApple() async {
    return await _auth.signInWithOAuth(
      OAuthProvider.apple,
      redirectTo: kIsWeb ? null : AppConfig.oauthRedirectUrl,
    );
  }

  static final List<VoidCallback> _signOutCallbacks = <VoidCallback>[];

  /// Registers a feature-level cleanup hook invoked on [signOut] without
  /// coupling core networking to feature modules.
  static void registerSignOutCallback(VoidCallback callback) {
    if (!_signOutCallbacks.contains(callback)) {
      _signOutCallbacks.add(callback);
    }
  }

  /// Unregisters a previously registered sign-out cleanup callback.
  static void unregisterSignOutCallback(VoidCallback callback) {
    _signOutCallbacks.remove(callback);
  }

  String? _guestCallbackPhone;

  /// Optional callback phone captured during an anonymous Guest SOS flow.
  /// Stored strictly in memory and sent to `service_requests.callback_phone`
  /// so anonymous guests never occupy `public.profiles.phone`.
  String? get guestCallbackPhone => _guestCallbackPhone;

  void setGuestCallbackPhone(String? phone) {
    final trimmed = phone?.trim() ?? '';
    _guestCallbackPhone = trimmed.isNotEmpty ? PhoneUtils.normalize(trimmed) : null;
  }

  void clearGuestCallbackPhone() {
    _guestCallbackPhone = null;
  }

  /// Builds profile write fields, ensuring anonymous guest sessions never write
  /// `phone` or `avatar_url` to `public.profiles`.
  static Map<String, dynamic> buildProfileWriteFields({
    required String fullName,
    String? phone,
    String? avatarUrl,
    required bool isAnonymous,
  }) {
    final trimmedPhone = phone?.trim() ?? '';
    final normalizedPhone =
        trimmedPhone.isNotEmpty ? PhoneUtils.normalize(trimmedPhone) : null;
    return <String, dynamic>{
      'full_name': fullName.trim(),
      if (!isAnonymous && normalizedPhone != null && normalizedPhone.isNotEmpty)
        'phone': normalizedPhone,
      if (!isAnonymous && avatarUrl != null && avatarUrl.isNotEmpty)
        'avatar_url': avatarUrl,
    };
  }

  /// Builds `create_service_request` RPC parameters, including `p_callback_phone`
  /// only when a non-empty callback number is supplied.
  static Map<String, dynamic> buildCreateServiceRequestParams({
    required double breakdownLat,
    required double breakdownLng,
    required String breakdownAddress,
    required String vehicleType,
    required String licensePlate,
    required String faultType,
    List<String> symptoms = const [],
    String diagnosticNotes = '',
    List<String> photoUrls = const [],
    bool isHighPriority = false,
    String? callbackPhone,
  }) {
    final trimmedPhone = callbackPhone?.trim() ?? '';
    final normalizedPhone =
        trimmedPhone.isNotEmpty ? PhoneUtils.normalize(trimmedPhone) : null;
    return <String, dynamic>{
      'p_breakdown_lat': breakdownLat,
      'p_breakdown_lng': breakdownLng,
      'p_breakdown_address': breakdownAddress,
      'p_vehicle_snapshot': {
        'vehicle_type': vehicleType,
        'plate': licensePlate,
      },
      'p_fault_type': faultType,
      'p_symptoms': symptoms,
      'p_diagnostic_notes': diagnosticNotes,
      'p_photo_urls': photoUrls,
      'p_is_high_priority': isHighPriority,
      if (normalizedPhone != null && normalizedPhone.isNotEmpty)
        'p_callback_phone': normalizedPhone,
    };
  }

  /// Prefers a registered motorist's `profiles.phone` and falls back to the
  /// per-request `service_requests.callback_phone` for anonymous guests.
  static String resolveRescueContactPhone({
    String? profilePhone,
    String? callbackPhone,
  }) {
    final prof = profilePhone?.trim() ?? '';
    if (prof.isNotEmpty) return prof;
    final cb = callbackPhone?.trim() ?? '';
    return cb;
  }

  Future<void> signOut() async {
    clearGuestCallbackPhone();
    for (final callback in List<VoidCallback>.of(_signOutCallbacks)) {
      try {
        callback();
      } catch (e) {
        debugPrint('SupabaseService.signOut callback error: $e');
      }
    }
    try {
      await _auth.signOut(scope: SignOutScope.local).timeout(
            const Duration(milliseconds: 250),
            onTimeout: () {},
          );
    } catch (e) {
      debugPrint('SupabaseService.signOut error: $e');
    }
  }

  /// Reads the authenticated user's validated account state from the Phase 2
  /// canonical `public.get_my_account_context()` RPC.
  ///
  /// Falls back to reading `public.profiles` + `public.mechanic_profiles` ONLY
  /// when the RPC does not exist yet on a pre-Migration-13 backend (PostgREST
  /// `PGRST202` / PostgreSQL `42883`). Fails closed (`role: unknown`,
  /// `isActive: false`, `sessionValid: false`) on any other error or missing
  /// profile. Never trusts client-mutable metadata or JWT `app_metadata`.
  Future<AuthAccountContext?> getAccountContext() async {
    final user = currentUser;
    if (user == null) return null;

    try {
      final rpcResult = await client.rpc('get_my_account_context');
      if (rpcResult is Map) {
        return AuthAccountContext.fromMap(
          Map<String, dynamic>.from(rpcResult),
        );
      }
      return AuthAccountContext(
        userId: user.id,
        role: RoadixAccountRole.unknown,
        isActive: false,
        isAnonymous: user.isAnonymous,
        sessionValid: false,
      );
    } on PostgrestException catch (e) {
      final rpcMissing = e.code == 'PGRST202' ||
          e.code == '42883' ||
          e.message.contains('get_my_account_context');
      if (!rpcMissing) {
        debugPrint('SupabaseService.getAccountContext RPC error: ${e.message}');
        return AuthAccountContext(
          userId: user.id,
          role: RoadixAccountRole.unknown,
          isActive: false,
          isAnonymous: user.isAnonymous,
          sessionValid: false,
        );
      }
      // Pre-Migration-13 compatibility fallback (removed once Migration 13 is deployed).
      return _fallbackGetAccountContextFromTables(user);
    } catch (e) {
      debugPrint('SupabaseService.getAccountContext error: $e');
      return AuthAccountContext(
        userId: user.id,
        role: RoadixAccountRole.unknown,
        isActive: false,
        isAnonymous: user.isAnonymous,
        sessionValid: false,
      );
    }
  }

  Future<AuthAccountContext> _fallbackGetAccountContextFromTables(
    User user,
  ) async {
    try {
      final profile = await client
          .from('profiles')
          .select('id, role, is_active, is_nid_verified')
          .eq('id', user.id)
          .maybeSingle();

      if (profile == null) {
        return AuthAccountContext(
          userId: user.id,
          role: RoadixAccountRole.unknown,
          isActive: false,
          isAnonymous: user.isAnonymous,
          sessionValid: false,
        );
      }

      final parsedRole =
          RoadixAccountRole.fromWireValue(profile['role']?.toString());
      var hasMechanicProfile = false;
      var mechanicVerified = false;
      String? workshopName;

      if (parsedRole == RoadixAccountRole.mechanic) {
        final mechanic = await client
            .from('mechanic_profiles')
            .select('profile_id, is_verified, workshop_name')
            .eq('profile_id', user.id)
            .maybeSingle();
        if (mechanic != null) {
          hasMechanicProfile = true;
          mechanicVerified = mechanic['is_verified'] == true;
          workshopName = mechanic['workshop_name']?.toString();
        }
      }

      return AuthAccountContext(
        userId: user.id,
        role: parsedRole,
        isActive: profile['is_active'] == true,
        isAnonymous: user.isAnonymous,
        isNidVerified: profile['is_nid_verified'] == true,
        hasMechanicProfile: hasMechanicProfile,
        mechanicVerified: mechanicVerified,
        workshopName: workshopName,
      );
    } catch (e) {
      debugPrint('SupabaseService._fallbackGetAccountContextFromTables error: $e');
      return AuthAccountContext(
        userId: user.id,
        role: RoadixAccountRole.unknown,
        isActive: false,
        isAnonymous: user.isAnonymous,
        sessionValid: false,
      );
    }
  }

  /// Reads the authoritative canonical role via [getAccountContext].
  /// Never trusts client-mutable `user_metadata` or JWT `app_metadata`.
  Future<String?> getUserRole() async {
    final ctx = await getAccountContext();
    return ctx?.rawRole;
  }

  Future<void> createOrUpdateProfile({
    required String fullName,
    String? phone,
    String role = 'motorist',
    String? avatarUrl,
  }) async {
    final uid = _requireUserId('create or update profile');

    final existing = await client
        .from('profiles')
        .select('id, role')
        .eq('id', uid)
        .maybeSingle();

    final updateFields = buildProfileWriteFields(
      fullName: fullName,
      phone: phone,
      avatarUrl: avatarUrl,
      isAnonymous: isAnonymous,
    );

    if (existing != null) {
      await client.from('profiles').update(updateFields).eq('id', uid);
      return;
    }

    await client.from('profiles').insert({
      'id': uid,
      'user_id': uid,
      ...updateFields,
    });
  }

  // ==========================================
  // 2. MOTORIST PROFILE & AVATAR STORAGE
  // ==========================================

  Future<Map<String, dynamic>?> getProfile() async {
    final uid = currentProfileId;
    if (uid.isEmpty) return null;
    final response = await client
        .from('profiles')
        .select()
        .eq('id', uid)
        .maybeSingle();
    return response;
  }

  Future<void> updateProfile({
    required String fullName,
    required String phone,
    String? avatarUrl,
  }) async {
    final uid = _requireUserId('update profile');
    final normalized = phone.trim().isNotEmpty ? PhoneUtils.normalize(phone) : '';
    final updateMap = <String, dynamic>{
      'full_name': fullName.trim(),
      'phone': normalized,
      if (avatarUrl != null && avatarUrl.isNotEmpty) 'avatar_url': avatarUrl,
    };
    await client.from('profiles').update(updateMap).eq('id', uid);
  }

  Future<void> updateAvatar(String avatarUrl) async {
    final uid = _requireUserId('update profile avatar');
    await client
        .from('profiles')
        .update({'avatar_url': avatarUrl}).eq('id', uid);
  }

  Future<String> uploadProfileAvatar(
    Uint8List bytes, {
    String fileExtension = 'jpg',
  }) async {
    _requireUserId('upload a profile picture');
    final normalizedExt = fileExtension.toLowerCase().replaceAll('.', '');
    final safeExt = switch (normalizedExt) {
      'png' => 'png',
      'webp' => 'webp',
      _ => 'jpg',
    };

    final uploadResult = await CloudinaryService().uploadImage(
      bytes,
      folder: 'roadix/avatars',
      fileExtension: safeExt,
    );
    await updateAvatar(uploadResult.secureUrl);
    return uploadResult.secureUrl;
  }

  Future<String> uploadFaultPhoto(
    Uint8List bytes, {
    String fileExtension = 'jpg',
  }) async {
    _requireUserId('upload fault photos');
    final safeExt = fileExtension.toLowerCase() == 'png' ? 'png' : 'jpg';
    final res = await CloudinaryService().uploadImage(
      bytes,
      folder: 'roadix/faults',
      fileExtension: safeExt,
    );
    return res.secureUrl;
  }

  /// Uploads a private verification document to the `mechanic-verifications`
  /// Supabase Storage bucket under `<auth.uid()>/<docType>_<stamp>.<ext>` with
  /// `upsert: false`, returning the private Storage object path.
  Future<String> uploadVerificationDocument(
    Uint8List bytes, {
    String fileExtension = 'jpg',
    String docType = 'document',
  }) async {
    final uid = _requireUserId('upload verification documents');
    final normalizedExt = fileExtension.toLowerCase().replaceAll('.', '');
    final (safeExt, mimeType) = switch (normalizedExt) {
      'png' => ('png', 'image/png'),
      'webp' => ('webp', 'image/webp'),
      'pdf' => ('pdf', 'application/pdf'),
      _ => ('jpg', 'image/jpeg'),
    };
    final safeDocType = switch (docType) {
      'nid_front' || 'nid_back' || 'trade_license' => docType,
      _ => 'document',
    };
    final stamp = DateTime.now().toUtc().microsecondsSinceEpoch;
    final objectPath = '$uid/${safeDocType}_$stamp.$safeExt';

    await client.storage.from('mechanic-verifications').uploadBinary(
          objectPath,
          bytes,
          fileOptions: FileOptions(
            contentType: mimeType,
            upsert: false,
          ),
        );
    return objectPath;
  }

  /// Generates a short-lived signed URL to preview a private verification
  /// object stored in `mechanic-verifications`.
  Future<String?> getSignedVerificationUrl(
    String objectPath, {
    int expiresInSeconds = 180,
  }) async {
    final trimmed = objectPath.trim();
    if (trimmed.isEmpty ||
        trimmed.startsWith('http://') ||
        trimmed.startsWith('https://')) {
      return null;
    }
    _requireUserId('create signed verification URL');
    return await client.storage
        .from('mechanic-verifications')
        .createSignedUrl(trimmed, expiresInSeconds);
  }

  // ==========================================
  // 3. DIGITAL GARAGE (VEHICLES)
  // ==========================================

  Future<List<Map<String, dynamic>>> getVehicles() async {
    final uid = currentProfileId;
    if (uid.isEmpty) return [];
    final response = await client
        .from('vehicles')
        .select()
        .eq('profile_id', uid)
        .order('created_at', ascending: true);
    return List<Map<String, dynamic>>.from(response);
  }

  Future<void> addVehicle({
    required String model,
    required String plate,
    required String type,
    required String fuel,
  }) async {
    final uid = _requireUserId('add a vehicle');
    await client.from('vehicles').insert({
      'profile_id': uid,
      'model': model.trim(),
      'plate': plate.trim().toUpperCase(),
      'type': type,
      'fuel': fuel,
      'is_primary': false,
    });
  }

  Future<void> updateVehicle({
    required String vehicleId,
    required String model,
    required String plate,
    required String type,
    required String fuel,
  }) async {
    final uid = _requireUserId('update a vehicle');
    await client
        .from('vehicles')
        .update({
          'model': model.trim(),
          'plate': plate.trim().toUpperCase(),
          'type': type,
          'fuel': fuel,
        })
        .eq('id', vehicleId)
        .eq('profile_id', uid);
  }

  Future<void> deleteVehicle(String vehicleId) async {
    final uid = _requireUserId('delete a vehicle');
    await client
        .from('vehicles')
        .delete()
        .eq('id', vehicleId)
        .eq('profile_id', uid);
  }

  // ==========================================
  // 4. EMERGENCY BROADCAST CONTACTS
  // ==========================================

  Future<List<Map<String, dynamic>>> getEmergencyContacts() async {
    final uid = currentProfileId;
    if (uid.isEmpty) return [];
    final response = await client
        .from('emergency_contacts')
        .select()
        .eq('profile_id', uid)
        .order('created_at', ascending: true);
    return List<Map<String, dynamic>>.from(response);
  }

  Future<void> addEmergencyContact({
    required String name,
    required String phone,
    required String relation,
  }) async {
    final uid = _requireUserId('add an emergency contact');
    await client.from('emergency_contacts').insert({
      'profile_id': uid,
      'name': name.trim(),
      'phone': PhoneUtils.normalize(phone),
      'relation': relation.trim(),
      'relationship': relation.trim(),
    });
  }

  Future<void> updateEmergencyContact({
    required String contactId,
    required String name,
    required String phone,
    required String relation,
  }) async {
    final uid = _requireUserId('update an emergency contact');
    await client
        .from('emergency_contacts')
        .update({
          'name': name.trim(),
          'phone': PhoneUtils.normalize(phone),
          'relation': relation.trim(),
          'relationship': relation.trim(),
        })
        .eq('id', contactId)
        .eq('profile_id', uid);
  }

  Future<void> deleteEmergencyContact(String contactId) async {
    final uid = _requireUserId('delete an emergency contact');
    await client
        .from('emergency_contacts')
        .delete()
        .eq('id', contactId)
        .eq('profile_id', uid);
  }

  // ==========================================
  // 5. PAYMENT & MFS WALLETS
  // ==========================================

  Future<List<Map<String, dynamic>>> getWallets() async {
    final uid = currentProfileId;
    if (uid.isEmpty) return [];
    final response = await client
        .from('wallets')
        .select()
        .eq('profile_id', uid)
        .order('created_at', ascending: true);
    return List<Map<String, dynamic>>.from(response);
  }

  Future<void> addWallet({
    required String provider,
    required String accountNumber,
  }) async {
    final uid = _requireUserId('add a wallet');
    await client.from('wallets').insert({
      'profile_id': uid,
      'provider': provider,
      'account_number': accountNumber.trim(),
      'is_primary': false,
    });
  }

  Future<void> setPrimaryWallet(String walletId) async {
    final uid = _requireUserId('set primary wallet');
    try {
      await client.rpc('set_primary_wallet', params: {'p_wallet_id': walletId});
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') {
        await client
            .from('wallets')
            .update({'is_primary': false})
            .eq('profile_id', uid);
        await client
            .from('wallets')
            .update({'is_primary': true})
            .eq('id', walletId)
            .eq('profile_id', uid);
      } else {
        rethrow;
      }
    }
  }

  Future<void> deleteWallet(String walletId) async {
    final uid = _requireUserId('delete a wallet');
    await client
        .from('wallets')
        .delete()
        .eq('id', walletId)
        .eq('profile_id', uid);
  }

  // ==========================================
  // 6. EMERGENCY DISPATCH & SERVICE REQUESTS
  // ==========================================

  Future<Map<String, dynamic>> createServiceRequest({
    required double breakdownLat,
    required double breakdownLng,
    required String breakdownAddress,
    required String vehicleType,
    required String licensePlate,
    required String faultType,
    List<String> symptoms = const [],
    String diagnosticNotes = '',
    List<String> photoUrls = const [],
    bool isHighPriority = false,
    String? callbackPhone,
  }) async {
    _requireUserId('create a service request');
    final explicitPhone = callbackPhone?.trim() ?? '';
    final effectiveCallbackPhone = explicitPhone.isNotEmpty
        ? explicitPhone
        : (isAnonymous ? _guestCallbackPhone : null);
    final params = buildCreateServiceRequestParams(
      breakdownLat: breakdownLat,
      breakdownLng: breakdownLng,
      breakdownAddress: breakdownAddress,
      vehicleType: vehicleType,
      licensePlate: licensePlate,
      faultType: faultType,
      symptoms: symptoms,
      diagnosticNotes: diagnosticNotes,
      photoUrls: photoUrls,
      isHighPriority: isHighPriority,
      callbackPhone: effectiveCallbackPhone,
    );
    dynamic response;
    try {
      response = await client.rpc('create_service_request', params: params);
    } on PostgrestException catch (e) {
      // Fallback for pre-Migration-14 backends lacking p_callback_phone.
      if (e.code == 'PGRST202' && params.containsKey('p_callback_phone')) {
        final legacyParams = Map<String, dynamic>.from(params)
          ..remove('p_callback_phone');
        response = await client.rpc(
          'create_service_request',
          params: legacyParams,
        );
      } else {
        rethrow;
      }
    }
    return Map<String, dynamic>.from(response as Map);
  }

  Future<Map<String, dynamic>> dispatchNextCandidate(String requestId) async {
    _requireUserId('dispatch mechanics');
    final response = await client.rpc(
      'dispatch_next_candidate',
      params: {'p_request_id': requestId},
    );
    return Map<String, dynamic>.from(response as Map);
  }

  Future<double> expandDispatchRadius(String requestId) async {
    _requireUserId('expand dispatch radius');
    final response = await client.rpc(
      'expand_dispatch_radius',
      params: {'p_request_id': requestId},
    );
    return (response as num).toDouble();
  }

  Future<Map<String, dynamic>?> getServiceRequest(String requestId) async {
    if (currentProfileId.isEmpty) return null;
    try {
      return await client
          .from('service_requests')
          .select()
          .eq('id', requestId)
          .maybeSingle();
    } catch (e) {
      debugPrint('getServiceRequest error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> getActiveServiceRequest() async {
    final userId = currentProfileId;
    if (userId.isEmpty) return null;
    try {
      return await client
          .from('service_requests')
          .select()
          .eq('motorist_id', userId)
          .inFilter('status', [
            'searching',
            'assigned',
            'en_route',
            'arrived',
            'diagnosing',
            'quote_pending',
            'servicing',
          ])
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();
    } catch (e) {
      debugPrint('getActiveServiceRequest error: $e');
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> getServiceRequestHistory() async {
    final userId = currentProfileId;
    if (userId.isEmpty) return [];
    try {
      final response = await client
          .from('service_requests')
          .select('*, quotations(*), transactions(*)')
          .eq('motorist_id', userId)
          .order('created_at', ascending: false);
      final rows = List<Map<String, dynamic>>.from(response);
      final mechanicIds = rows
          .map((r) => r['mechanic_id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (mechanicIds.isNotEmpty) {
        try {
          final profiles = await client
              .from('profiles')
              .select('id, full_name')
              .inFilter('id', mechanicIds);
          final names = <String, String>{};
          for (final p in (profiles as List)) {
            final id = p['id']?.toString();
            final name = p['full_name']?.toString();
            if (id != null && name != null && name.isNotEmpty) {
              names[id] = name;
            }
          }
          for (final r in rows) {
            final mid = r['mechanic_id']?.toString();
            if (mid != null && names.containsKey(mid)) {
              r['mechanic_name'] = names[mid];
            }
          }
        } catch (e) {
          debugPrint('getServiceRequestHistory mechanic enrichment warning: $e');
        }
      }
      return rows;
    } catch (e) {
      debugPrint('getServiceRequestHistory nested query error: $e');
      final response = await client
          .from('service_requests')
          .select()
          .eq('motorist_id', userId)
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(response);
    }
  }

  Future<void> cancelServiceRequest(
    String requestId, {
    String reason = 'Motorist cancelled',
  }) async {
    final uid = _requireUserId('cancel a service request');
    await client
        .from('service_requests')
        .update({
          'status': 'cancelled',
          'cancellation_reason': reason,
          'cancelled_at': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('id', requestId)
        .eq('motorist_id', uid);
  }

  Future<Map<String, dynamic>?> getAssignedMechanic(String mechanicId) async {
    if (currentProfileId.isEmpty) return null;
    try {
      final profile = await client
          .from('profiles')
          .select('full_name, phone, avatar_url')
          .eq('id', mechanicId)
          .maybeSingle();
      final mechanic = await client
          .from('mechanic_profiles')
          .select(
            'workshop_name, workshop_address, rating, total_rescues, specializations, vehicle_specializations, current_location',
          )
          .eq('profile_id', mechanicId)
          .maybeSingle();
      if (profile == null && mechanic == null) return null;
      final coords =
          GeometryUtils.parsePostgisPoint(mechanic?['current_location']);
      return {
        ...profile ?? {},
        ...mechanic ?? {},
        if (coords != null) ...{
          'mechanic_lat': coords.$1,
          'mechanic_lng': coords.$2,
        },
      };
    } catch (e) {
      debugPrint('getAssignedMechanic error: $e');
      return null;
    }
  }

  Future<(double lat, double lng)?> getMechanicCoordinates(
      String mechanicId) async {
    if (currentProfileId.isEmpty) return null;
    try {
      final res = await client
          .from('mechanic_profiles')
          .select('current_location')
          .eq('profile_id', mechanicId)
          .maybeSingle();
      return GeometryUtils.parsePostgisPoint(res?['current_location']);
    } catch (_) {
      return null;
    }
  }

  // ==========================================
  // 7. MECHANIC WORKFLOW, KYC & TELEMETRY
  // ==========================================

  Future<Map<String, dynamic>?> getMechanicProfile(String profileId) async {
    if (profileId.isEmpty || currentProfileId.isEmpty) return null;
    return await client
        .from('mechanic_profiles')
        .select()
        .eq('profile_id', profileId)
        .maybeSingle();
  }

  Future<Map<String, dynamic>> ensureMechanicProfile({
    String? workshopName,
    String? workshopAddress,
  }) async {
    final uid = _requireUserId('initialize mechanic profile');
    final existing = await getMechanicProfile(uid);
    if (existing != null) return existing;

    final inserted = await client
        .from('mechanic_profiles')
        .insert({
          'profile_id': uid,
          'workshop_name': workshopName ?? 'Independent Auto Workshop',
          'workshop_address': workshopAddress ?? 'Dhaka, Bangladesh',
          'vehicle_specializations': ['Passenger Car'],
          'specializations': ['General Automotive Breakdown'],
        })
        .select()
        .single();

    return Map<String, dynamic>.from(inserted);
  }

  Future<Map<String, dynamic>?> getMechanicVerification() async {
    final uid = currentProfileId;
    if (uid.isEmpty) return null;
    try {
      return await client
          .from('mechanic_verifications')
          .select()
          .eq('profile_id', uid)
          .maybeSingle();
    } catch (e) {
      debugPrint('getMechanicVerification error: $e');
      return null;
    }
  }

  /// Builds the RPC payload for the 5-argument `submit_mechanic_verification` RPC.
  @visibleForTesting
  static Map<String, dynamic> buildVerificationSubmissionParams({
    required String nidNumber,
    required String tradeLicenseNumber,
    String? nidFrontUrl,
    String? nidBackUrl,
    String? tradeLicenseUrl,
  }) {
    final cleanFront = nidFrontUrl?.trim();
    final cleanBack = nidBackUrl?.trim();
    final cleanLicense = tradeLicenseUrl?.trim();
    return <String, dynamic>{
      'p_nid_number': nidNumber.trim(),
      'p_trade_license_number': tradeLicenseNumber.trim(),
      if (cleanFront != null && cleanFront.isNotEmpty)
        'p_nid_front_url': cleanFront,
      if (cleanBack != null && cleanBack.isNotEmpty)
        'p_nid_back_url': cleanBack,
      if (cleanLicense != null && cleanLicense.isNotEmpty)
        'p_trade_license_url': cleanLicense,
    };
  }

  /// Submits real NID and Trade License documents for admin verification review.
  Future<Map<String, dynamic>> submitMechanicVerification({
    required String nidNumber,
    required String tradeLicenseNumber,
    String? nidFrontUrl,
    String? nidBackUrl,
    String? tradeLicenseUrl,
  }) async {
    _requireUserId('submit workshop verification documents');
    final res = await client.rpc(
      'submit_mechanic_verification',
      params: buildVerificationSubmissionParams(
        nidNumber: nidNumber,
        tradeLicenseNumber: tradeLicenseNumber,
        nidFrontUrl: nidFrontUrl,
        nidBackUrl: nidBackUrl,
        tradeLicenseUrl: tradeLicenseUrl,
      ),
    );
    return Map<String, dynamic>.from(res as Map);
  }

  Future<Map<String, dynamic>?> getStandardRateCard({
    required String faultType,
    required String vehicleType,
  }) async {
    if (currentProfileId.isEmpty) return null;
    final normalizedFault = faultType.trim() == 'General Breakdown'
        ? 'General Automotive Breakdown'
        : faultType.trim();
    try {
      return await client
          .from('standard_rate_cards')
          .select()
          .eq('fault_type', normalizedFault)
          .eq('vehicle_type', vehicleType.trim())
          .maybeSingle();
    } catch (e) {
      debugPrint('getStandardRateCard error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> getActiveMechanicRescue(
      String mechanicId) async {
    if (mechanicId.isEmpty || currentProfileId.isEmpty) return null;
    try {
      return await client
          .from('service_requests')
          .select('*, motorist:motorist_id(id, full_name, phone)')
          .eq('mechanic_id', mechanicId)
          .inFilter('status', [
            'assigned',
            'en_route',
            'arrived',
            'diagnosing',
            'quote_pending',
            'servicing',
          ])
          .order('updated_at', ascending: false)
          .limit(1)
          .maybeSingle();
    } catch (_) {
      return await client
          .from('service_requests')
          .select()
          .eq('mechanic_id', mechanicId)
          .inFilter('status', [
            'assigned',
            'en_route',
            'arrived',
            'diagnosing',
            'quote_pending',
            'servicing',
          ])
          .order('updated_at', ascending: false)
          .limit(1)
          .maybeSingle();
    }
  }

  Future<Map<String, dynamic>?> getMotoristProfile(String motoristId) async {
    if (motoristId.isEmpty || currentProfileId.isEmpty) return null;
    try {
      return await client
          .from('profiles')
          .select('id, full_name, phone, avatar_url')
          .eq('id', motoristId)
          .maybeSingle();
    } catch (_) {
      return null;
    }
  }

  Stream<List<Map<String, dynamic>>> streamServiceRequest(String requestId) {
    return client
        .from('service_requests')
        .stream(primaryKey: ['id'])
        .eq('id', requestId);
  }

  Stream<List<Map<String, dynamic>>> streamIncomingOffers(String mechanicId) {
    return client
        .from('dispatch_offers')
        .stream(primaryKey: ['id'])
        .eq('mechanic_id', mechanicId);
  }

  Stream<List<Map<String, dynamic>>> streamQuotations(String requestId) {
    return client
        .from('quotations')
        .stream(primaryKey: ['id'])
        .eq('request_id', requestId);
  }

  Future<Map<String, dynamic>> updateMechanicWorkshopProfile({
    required String workshopName,
    required String workshopAddress,
    required List<String> faultSpecializations,
    List<String>? vehicleSpecializations,
  }) async {
    final uid = _requireUserId('update workshop profile');
    final cleanName = workshopName.trim();
    final cleanAddress = workshopAddress.trim();
    if (cleanName.length < 3) {
      throw ArgumentError('Workshop name must be at least 3 characters.');
    }
    if (cleanAddress.length < 4) {
      throw ArgumentError('Workshop address must be at least 4 characters.');
    }
    final cleanFaults = faultSpecializations
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    if (cleanFaults.isEmpty) {
      throw ArgumentError('Select at least one service specialization.');
    }
    final payload = <String, dynamic>{
      'workshop_name': cleanName,
      'workshop_address': cleanAddress,
      'specializations': cleanFaults,
      if (vehicleSpecializations != null && vehicleSpecializations.isNotEmpty)
        'vehicle_specializations': vehicleSpecializations,
    };
    final updated = await client
        .from('mechanic_profiles')
        .update(payload)
        .eq('profile_id', uid)
        .select()
        .single();
    return Map<String, dynamic>.from(updated);
  }

  Future<List<Map<String, dynamic>>> getMechanicServiceHistory() async {
    final uid = currentProfileId;
    if (uid.isEmpty) return [];
    try {
      final response = await client
          .from('service_requests')
          .select('*, quotations(*), transactions(*)')
          .eq('mechanic_id', uid)
          .order('created_at', ascending: false);
      final rows = List<Map<String, dynamic>>.from(response);
      final motoristIds = rows
          .map((r) => r['motorist_id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet()
          .toList();
      if (motoristIds.isNotEmpty) {
        try {
          final profiles = await client
              .from('profiles')
              .select('id, full_name')
              .inFilter('id', motoristIds);
          final names = <String, String>{};
          for (final p in (profiles as List)) {
            final id = p['id']?.toString();
            final name = p['full_name']?.toString();
            if (id != null && name != null && name.isNotEmpty) {
              names[id] = name;
            }
          }
          for (final r in rows) {
            final mid = r['motorist_id']?.toString();
            if (mid != null && names.containsKey(mid)) {
              r['motorist_name'] = names[mid];
            }
          }
        } catch (e) {
          debugPrint('getMechanicServiceHistory motorist enrichment warning: $e');
        }
      }
      return rows;
    } catch (e) {
      debugPrint('getMechanicServiceHistory error: $e');
      return [];
    }
  }

  Future<void> updateMechanicSpecializations({
    required List<String> vehicleSpecializations,
    List<String>? serviceSpecializations,
  }) async {
    final uid = _requireUserId('update workshop specializations');
    final payload = <String, dynamic>{
      'vehicle_specializations': vehicleSpecializations,
      'specializations': ?serviceSpecializations,
    };
    await client
        .from('mechanic_profiles')
        .update(payload)
        .eq('profile_id', uid);
  }

  Future<void> updateMechanicDuty(bool isOnDuty) async {
    final uid = _requireUserId('update duty status');
    await client
        .from('mechanic_profiles')
        .update({'is_on_duty': isOnDuty})
        .eq('profile_id', uid);
  }

  Future<void> updateMechanicLocation({
    required double lat,
    required double lng,
  }) async {
    _requireUserId('update mechanic telemetry');
    await client.rpc(
      'update_mechanic_location',
      params: {'p_lat': lat, 'p_lng': lng},
    );
  }

  Future<Map<String, dynamic>?> getActiveDispatchStatus(String requestId) async {
    if (currentProfileId.isEmpty) return null;
    try {
      final response = await client.rpc(
        'get_active_dispatch_status',
        params: {'p_request_id': requestId},
      );
      if (response is Map<String, dynamic>) return response;
      if (response is Map) return Map<String, dynamic>.from(response);
      return null;
    } on PostgrestException catch (e) {
      if (e.code == 'PGRST202') return null;
      debugPrint('getActiveDispatchStatus error: $e');
      return null;
    } catch (e) {
      debugPrint('getActiveDispatchStatus error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>?> getLatestOfferForRequest(
      String requestId) async {
    if (currentProfileId.isEmpty) return null;
    final sanitized = await getActiveDispatchStatus(requestId);
    if (sanitized != null && sanitized['latest_offer_status'] != null) {
      return {
        'status': sanitized['latest_offer_status'],
        'workshop_name': sanitized['workshop_name'],
        'expires_at': sanitized['expires_at'],
        'remaining_seconds': sanitized['remaining_seconds'],
        'has_active_offer': sanitized['has_active_offer'] == true,
      };
    }
    try {
      return await client
          .from('dispatch_offers')
          .select()
          .eq('request_id', requestId)
          .order('offered_at', ascending: false)
          .limit(1)
          .maybeSingle();
    } catch (_) {
      return null;
    }
  }

  Future<List<Map<String, dynamic>>> listNearbyVerifiedWorkshops({
    required double lat,
    required double lng,
    double radiusMeters = 15000,
  }) async {
    if (currentProfileId.isEmpty) return [];
    try {
      final response = await client.rpc(
        'list_nearby_verified_workshops',
        params: {
          'p_lat': lat,
          'p_lng': lng,
          'p_radius_meters': radiusMeters,
        },
      );
      if (response is List) {
        return response
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
      }
      return [];
    } catch (e) {
      debugPrint('listNearbyVerifiedWorkshops error: $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> getIncomingOffers() async {
    final uid = currentProfileId;
    if (uid.isEmpty) return [];
    final res = await client
        .from('dispatch_offers')
        .select('*, service_requests(*)')
        .eq('mechanic_id', uid)
        .eq('status', 'offered')
        .gt('expires_at', DateTime.now().toUtc().toIso8601String())
        .order('offered_at', ascending: false);
    return List<Map<String, dynamic>>.from(res);
  }

  Future<bool> acceptDispatchOffer({
    required String requestId,
    required String offerId,
  }) async {
    _requireUserId('accept dispatch offer');
    final response = await client.rpc(
      'accept_dispatch_offer',
      params: {'p_request_id': requestId, 'p_offer_id': offerId},
    );
    return response == true;
  }

  Future<bool> rejectDispatchOffer(String offerId) async {
    _requireUserId('decline dispatch offer');
    final response = await client.rpc(
      'reject_dispatch_offer',
      params: {'p_offer_id': offerId},
    );
    return response == true;
  }

  Future<void> updateServiceStatus({
    required String requestId,
    required String status,
  }) async {
    final uid = _requireUserId('update service status');
    await client
        .from('service_requests')
        .update({'status': status})
        .eq('id', requestId)
        .eq('mechanic_id', uid);
  }

  // ==========================================
  // 8. QUOTATIONS & SETTLEMENT
  // ==========================================

  Future<Map<String, dynamic>> submitQuotation({
    required String requestId,
    required double diagnosticFee,
    required double laborFee,
    required double partsFee,
    Map<String, dynamic> lineItems = const {},
  }) async {
    _requireUserId('submit quotation');
    final response = await client.rpc(
      'submit_quotation',
      params: {
        'p_request_id': requestId,
        'p_diagnostic_fee': diagnosticFee,
        'p_labor_fee': laborFee,
        'p_parts_fee': partsFee,
        'p_line_items': lineItems,
      },
    );
    return Map<String, dynamic>.from(response as Map);
  }

  Future<bool> respondToQuotation({
    required String quotationId,
    required String decision,
  }) async {
    _requireUserId('respond to quotation');
    final response = await client.rpc(
      'respond_to_quotation',
      params: {'p_quotation_id': quotationId, 'p_decision': decision},
    );
    return response == true;
  }

  Future<Map<String, dynamic>?> getQuotationForRequest(
      String requestId) async {
    if (currentProfileId.isEmpty) return null;
    try {
      return await client
          .from('quotations')
          .select()
          .eq('request_id', requestId)
          .order('created_at', ascending: false)
          .limit(1)
          .maybeSingle();
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> confirmCashSettlement({
    required String requestId,
    String? quotationId,
  }) async {
    _requireUserId('confirm cash settlement');
    final response = await client.rpc(
      'confirm_cash_settlement',
      params: {
        'p_request_id': requestId,
        if (quotationId != null && quotationId.isNotEmpty)
          'p_quotation_id': quotationId,
      },
    );
    return Map<String, dynamic>.from(response as Map);
  }

  // ==========================================
  // 9. REVIEWS & RATINGS
  // ==========================================

  Future<void> submitReview({
    required String requestId,
    required String mechanicId,
    required int rating,
    String? motoristId,
    String? comment,
  }) async {
    final uid = motoristId ?? _requireUserId('submit a review');
    final payload = <String, dynamic>{
      'request_id': requestId,
      'motorist_id': uid,
      'mechanic_id': mechanicId,
      'rating': rating,
      if (comment != null && comment.isNotEmpty) 'comment': comment,
    };
    await client.from('reviews').insert(payload);
  }
}
