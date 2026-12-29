import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../../app/router/app_routes.dart';
import '../../../../app/router/route_guards.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/models/geo_point.dart';
import '../../../../core/network/supabase_service.dart';
import '../../../../core/services/geocoding_service.dart';
import '../../../../core/utils/geometry_utils.dart';
import '../../../../core/utils/phone_utils.dart';
import '../../../../shared/widgets/roadix_map_view.dart';
import '../../../auth/presentation/screens/login_screen.dart';
import '../widgets/mechanic_earnings_history_sheet.dart';
import '../widgets/mechanic_quote_sheet.dart';
import '../widgets/mechanic_verification_card.dart';
import '../widgets/workshop_profile_editor_sheet.dart';

class MechanicHomeScreen extends StatefulWidget {
  const MechanicHomeScreen({super.key});

  @override
  State<MechanicHomeScreen> createState() => _MechanicHomeScreenState();
}

class _MechanicHomeScreenState extends State<MechanicHomeScreen> {
  final SupabaseService _db = SupabaseService();

  bool _isLoading = true;
  String? _loadError;
  String _profileId = '';
  Map<String, dynamic>? _mechanicProfile;
  Map<String, dynamic>? _verificationRecord;
  bool _isOnDuty = false;
  bool _isVerified = false;
  List<String> _vehicleSpecializations = [];
  List<String> _faultSpecializations = [];
  List<Map<String, dynamic>> _serviceHistory = [];

  // Active Offer & Service Request
  Map<String, dynamic>? _activeOffer;
  int _offerCountdown = 45;
  Timer? _offerTimer;
  Timer? _refreshTimer;
  Timer? _telemetryTimer;
  bool _isPushingLocation = false;
  bool _isPollingOffers = false;
  double? _lastKnownMechanicLat;
  double? _lastKnownMechanicLng;
  String? _locationError;
  bool _locationPermissionDeniedForever = false;
  DateTime? _lastLocationSyncAt;

  Map<String, dynamic>? _activeRescue;
  StreamSubscription? _offerSub;
  StreamSubscription? _requestSub;

  static const List<String> _canonicalCategories = [
    'Passenger Car',
    'Motorcycle',
    'Light Commercial',
  ];

  @override
  void initState() {
    super.initState();
    _initMechanicState();
  }

  @override
  void dispose() {
    _stopTelemetryStream();
    _offerTimer?.cancel();
    _refreshTimer?.cancel();
    _offerSub?.cancel();
    _requestSub?.cancel();
    super.dispose();
  }

  Future<void> _initMechanicState() async {
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      if (!_db.isAuthenticated) {
        if (mounted) {
          setState(() {
            _isLoading = false;
            _loadError = 'Sign in with a verified workshop account to access dispatch.';
          });
        }
        return;
      }

      _profileId = _db.currentProfileId;
      final profile = await _db.ensureMechanicProfile();
      final results = await Future.wait<dynamic>([
        _db.getMechanicVerification(),
        _db.getMechanicServiceHistory(),
      ]);
      final verification = results[0] as Map<String, dynamic>?;
      final history = results[1] as List<Map<String, dynamic>>;
      if (mounted) {
        setState(() {
          _mechanicProfile = profile;
          _verificationRecord = verification;
          _serviceHistory = history;
          _isVerified = profile['is_verified'] as bool? ?? false;
          _isOnDuty = profile['is_on_duty'] as bool? ?? false;
          _vehicleSpecializations = List<String>.from(
            profile['vehicle_specializations'] ?? ['Passenger Car', 'Motorcycle'],
          );
          _faultSpecializations = List<String>.from(
            profile['specializations'] ?? ['General Automotive Breakdown'],
          );
          _isLoading = false;
        });
        if (_isOnDuty) {
          _startTelemetryStream();
        }
      }

      await _pollForOffersAndRescues();
      _setupRealtime();

      _refreshTimer?.cancel();
      _refreshTimer = Timer.periodic(const Duration(seconds: 4), (_) {
        if (mounted) _pollForOffersAndRescues();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _loadError = ErrorFormatter.format(e);
        });
      }
    }
  }

  Future<void> _refreshVerificationRecord() async {
    final rec = await _db.getMechanicVerification();
    final profile = _profileId.isNotEmpty
        ? await _db.getMechanicProfile(_profileId)
        : null;
    if (!mounted) return;
    setState(() {
      _verificationRecord = rec;
      if (profile != null) {
        _mechanicProfile = profile;
        _isVerified = profile['is_verified'] as bool? ?? false;
        _isOnDuty = profile['is_on_duty'] as bool? ?? false;
      }
    });
    if (!_isOnDuty) {
      _stopTelemetryStream();
    }
  }

  void _setupRealtime() {
    _offerSub?.cancel();
    _offerSub = _db.streamIncomingOffers(_profileId).listen(
      (offers) {
        if (!mounted) return;
        final active = offers.where((o) => o['status'] == 'offered').toList();
        if (active.isNotEmpty) {
          // Hydrate nested service_requests details when Realtime fires.
          _pollForOffersAndRescues();
        } else if (_activeOffer != null) {
          setState(() => _activeOffer = null);
          _offerTimer?.cancel();
        }
      },
      onError: (_) {},
    );
  }

  Future<void> _pollForOffersAndRescues() async {
    if (_isPollingOffers || !mounted) return;
    _isPollingOffers = true;
    try {
      // Fetch incoming offers and active assigned rescue concurrently.
      final results = await Future.wait<dynamic>([
        _db.getIncomingOffers(),
        _db.getActiveMechanicRescue(_profileId),
      ]);
      if (!mounted) return;
      final offers = results[0] as List<Map<String, dynamic>>;
      final activeReq = results[1] as Map<String, dynamic>?;

      if (offers.isNotEmpty && activeReq == null) {
        _setIncomingOffer(offers.first);
      } else if (offers.isEmpty && _activeOffer != null) {
        setState(() => _activeOffer = null);
        _offerTimer?.cancel();
      }

      final wasActive = _activeRescue != null;
      final history = (wasActive && activeReq == null)
          ? await _db.getMechanicServiceHistory()
          : null;

      if (mounted) {
        setState(() {
          _activeRescue = activeReq;
          if (history != null) {
            _serviceHistory = history;
          }
        });
      }
    } catch (_) {
    } finally {
      _isPollingOffers = false;
    }
  }

  void _setIncomingOffer(Map<String, dynamic> offer) {
    if (!mounted || _activeOffer?['id'] == offer['id']) return;

    final expiresAtStr = offer['expires_at'] as String?;
    int remaining = 45;
    if (expiresAtStr != null) {
      final expiresAt = DateTime.tryParse(expiresAtStr)?.toUtc();
      if (expiresAt != null) {
        remaining = expiresAt.difference(DateTime.now().toUtc()).inSeconds;
      }
    }

    if (remaining <= 0) return;

    setState(() {
      _activeOffer = offer;
      _offerCountdown = remaining;
    });

    _offerTimer?.cancel();
    _offerTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_offerCountdown > 1) {
        if (mounted) setState(() => _offerCountdown--);
      } else {
        timer.cancel();
        if (mounted) {
          setState(() => _activeOffer = null);
          _pollForOffersAndRescues();
        }
      }
    });
  }

  // --------------------------------------------------------------------------
  // ACTIONS
  // --------------------------------------------------------------------------

  Future<bool> _ensureLocationPermission({bool requestIfDenied = false}) async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        if (mounted) {
          setState(() {
            _locationError =
                'Device GPS is disabled. Turn on location services to go On Duty and sync nearby dispatches.';
            _locationPermissionDeniedForever = false;
          });
        }
        return false;
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && requestIfDenied) {
        permission = await Geolocator.requestPermission();
      }

      if (permission == LocationPermission.denied) {
        if (mounted) {
          setState(() {
            _locationError =
                'Location permission is required to receive nearby dispatches.';
            _locationPermissionDeniedForever = false;
          });
        }
        return false;
      }

      if (permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(() {
            _locationError =
                'Location permission is permanently denied. Enable it in App Settings.';
            _locationPermissionDeniedForever = true;
          });
        }
        return false;
      }

      if (mounted && _locationError != null) {
        setState(() {
          _locationError = null;
          _locationPermissionDeniedForever = false;
        });
      }
      return true;
    } catch (e) {
      if (mounted) {
        setState(() {
          _locationError = 'Unable to check location permission: ${ErrorFormatter.format(e)}';
        });
      }
      return false;
    }
  }

  Future<void> _toggleDuty(bool value) async {
    // Unverified mechanics cannot go on duty.
    if (value && !_isVerified) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Verification pending. Submit NID & Trade License and wait for administrator approval.',
          ),
          backgroundColor: AppColors.caliperCrimson,
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }

    if (value) {
      final hasLocation = await _ensureLocationPermission(requestIfDenied: true);
      if (!hasLocation) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _locationError ?? 'Location permission is required to go On Duty.',
            ),
            backgroundColor: AppColors.caliperCrimson,
            action: _locationPermissionDeniedForever
                ? SnackBarAction(
                    label: 'Settings',
                    textColor: Colors.white,
                    onPressed: () {
                      Geolocator.openAppSettings();
                    },
                  )
                : null,
          ),
        );
        return;
      }
    }

    setState(() => _isOnDuty = value);
    try {
      await _db.updateMechanicDuty(value);
      if (value) {
        _startTelemetryStream();
      } else {
        _stopTelemetryStream();
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(value ? 'You are now ON DUTY (Receiving Dispatches)' : 'You are now OFF DUTY'),
          backgroundColor: value ? AppColors.emeraldDark : AppColors.slateMuted,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isOnDuty = !value);
      _stopTelemetryStream();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to update status: ${ErrorFormatter.format(e)}')),
      );
    }
  }

  void _startTelemetryStream() {
    _telemetryTimer?.cancel();
    _pushCurrentLocation();
    _telemetryTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (_isOnDuty && mounted) {
        _pushCurrentLocation();
      }
    });
  }

  void _stopTelemetryStream() {
    _telemetryTimer?.cancel();
    _telemetryTimer = null;
  }

  Future<void> _pushCurrentLocation({bool requestIfDenied = false}) async {
    if (_isPushingLocation) return;
    _isPushingLocation = true;

    try {
      final permitted = await _ensureLocationPermission(
        requestIfDenied: requestIfDenied,
      );
      if (!permitted) return;

      Position? pos;
      String? gpsReadError;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 6),
          ),
        );
      } catch (e) {
        gpsReadError = ErrorFormatter.format(e);
      }

      pos ??= await _tryGetLastKnownPosition();

      double? pushLat;
      double? pushLng;
      if (pos != null) {
        pushLat = pos.latitude;
        pushLng = pos.longitude;
        _lastKnownMechanicLat = pushLat;
        _lastKnownMechanicLng = pushLng;
      } else if (_lastKnownMechanicLat != null && _lastKnownMechanicLng != null) {
        pushLat = _lastKnownMechanicLat;
        pushLng = _lastKnownMechanicLng;
      }

      if (pushLat == null || pushLng == null) {
        if (mounted) {
          setState(() {
            _locationError = gpsReadError ??
                'Unable to acquire GPS fix. Move outdoors or retry location sync.';
          });
        }
        return;
      }

      try {
        await _db.updateMechanicLocation(lat: pushLat, lng: pushLng);
        if (mounted) {
          setState(() {
            _locationError = null;
            _locationPermissionDeniedForever = false;
            _lastLocationSyncAt = DateTime.now();
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _locationError =
                'Could not sync workshop location: ${ErrorFormatter.format(e)}';
          });
        }
      }
    } finally {
      _isPushingLocation = false;
    }
  }

  Future<Position?> _tryGetLastKnownPosition() async {
    try {
      return await Geolocator.getLastKnownPosition();
    } catch (_) {
      return null;
    }
  }

  Future<void> _toggleSpecialization(String category) async {
    final updated = List<String>.from(_vehicleSpecializations);
    if (updated.contains(category)) {
      if (updated.length == 1) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('At least one vehicle category is required.')),
        );
        return;
      }
      updated.remove(category);
    } else {
      updated.add(category);
    }

    setState(() => _vehicleSpecializations = updated);
    try {
      await _db.updateMechanicSpecializations(vehicleSpecializations: updated);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Vehicle Specializations updated: ${updated.join(', ')}'),
          backgroundColor: AppColors.emeraldGps,
          duration: const Duration(seconds: 1),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Update failed: ${ErrorFormatter.format(e)}')),
      );
    }
  }

  Future<void> _acceptOffer() async {
    if (_activeOffer == null) return;
    final offerId = _activeOffer!['id'] as String;
    final requestId = _activeOffer!['request_id'] as String;

    try {
      final success = await _db.acceptDispatchOffer(
        requestId: requestId,
        offerId: offerId,
      );
      _offerTimer?.cancel();
      if (!mounted) return;
      setState(() => _activeOffer = null);

      if (success) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Dispatch Offer Accepted! Mobilizing to scene.'),
            backgroundColor: AppColors.emeraldGps,
          ),
        );
        await _pollForOffersAndRescues();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Offer expired or was assigned to another workshop.'),
            backgroundColor: AppColors.caliperCrimson,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error accepting offer: $e')),
      );
    }
  }

  Future<void> _rejectOffer() async {
    if (_activeOffer == null) return;
    final offerId = _activeOffer!['id'] as String;

    try {
      await _db.rejectDispatchOffer(offerId);
      _offerTimer?.cancel();
      if (!mounted) return;
      setState(() => _activeOffer = null);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Offer declined.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error declining offer: $e')),
      );
    }
  }

  Future<void> _advanceRescueStatus(String nextStatus) async {
    if (_activeRescue == null) return;
    final requestId = _activeRescue!['id'] as String;

    try {
      await _db.updateServiceStatus(requestId: requestId, status: nextStatus);
      await _pollForOffersAndRescues();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Status updated to: ${nextStatus.toUpperCase()}'),
          backgroundColor: AppColors.emeraldGps,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to advance status: $e')),
      );
    }
  }

  void _openQuotationBuilder() {
    if (_activeRescue == null) return;
    final requestId = _activeRescue!['id'] as String;
    final faultType = _activeRescue!['fault_type']?.toString();
    final snapshot = _activeRescue!['vehicle_snapshot'] as Map<String, dynamic>?;
    final vehicleType = snapshot?['vehicle_type']?.toString();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => MechanicQuoteSheet(
        requestId: requestId,
        faultType: faultType,
        vehicleType: vehicleType,
        onQuotationSent: () {
          Navigator.pop(ctx);
          _pollForOffersAndRescues();
        },
      ),
    );
  }

  void _openWorkshopProfileEditor() {
    final name = _mechanicProfile?['workshop_name']?.toString() ??
        'Independent Auto Workshop';
    final address =
        _mechanicProfile?['workshop_address']?.toString() ?? 'Dhaka';
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => WorkshopProfileEditorSheet(
        initialName: name,
        initialAddress: address,
        initialFaultSpecializations: _faultSpecializations,
        supabaseService: _db,
        onSaved: (updated) async {
          if (!mounted) return;
          setState(() {
            _mechanicProfile = updated;
            _faultSpecializations = List<String>.from(
              updated['specializations'] ?? _faultSpecializations,
            );
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Workshop profile updated.'),
              backgroundColor: AppColors.emeraldDark,
            ),
          );
        },
      ),
    );
  }

  Future<void> _openEarningsHistorySheet() async {
    final refreshed = await _db.getMechanicServiceHistory();
    if (!mounted) return;
    setState(() => _serviceHistory = refreshed);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => MechanicEarningsHistorySheet(history: _serviceHistory),
    );
  }

  // --------------------------------------------------------------------------
  // UI PRESENTATION
  // --------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: AppColors.porcelainBg,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.caliperCrimson),
        ),
      );
    }

    if (_loadError != null) {
      return Scaffold(
        backgroundColor: AppColors.porcelainBg,
        appBar: AppBar(title: const Text('Mechanic Console')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.handyman_outlined,
                  size: 44,
                  color: AppColors.caliperCrimson,
                ),
                const SizedBox(height: 12),
                Text(
                  _loadError!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: AppColors.chassisText,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 18),
                ElevatedButton(
                  onPressed: _db.isAuthenticated
                      ? _initMechanicState
                      : () => navigateRoot(
                            context,
                            route: AppRoutes.login,
                            fallbackWidget: const LoginScreen(),
                          ),
                  child: Text(_db.isAuthenticated ? 'Retry' : 'Go to Sign In'),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final workshopName = _mechanicProfile?['workshop_name'] ?? 'ROADIX Partner Workshop';
    final workshopAddress = _mechanicProfile?['workshop_address'] ?? 'Dhaka';
    final rating = (_mechanicProfile?['rating'] as num?)?.toDouble() ?? 5.0;
    final totalRescues = _mechanicProfile?['total_rescues'] ?? 0;

    return Scaffold(
      backgroundColor: AppColors.porcelainBg,
      appBar: AppBar(
        backgroundColor: AppColors.cardWhite,
        elevation: 0,
        automaticallyImplyLeading: false,
        leading: const Padding(
          padding: EdgeInsets.only(left: 12),
          child: Icon(
            Icons.build_circle_outlined,
            color: AppColors.hazardAmber,
            size: 26,
          ),
        ),
        title: Text(
          workshopName,
          style: const TextStyle(
            color: AppColors.chassisText,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout, color: AppColors.crimsonHover, size: 20),
            tooltip: 'Sign Out',
            onPressed: () async {
              try {
                await _db.signOut();
              } catch (e) {
                debugPrint('Mechanic HomeScreen signOut error: $e');
              } finally {
                if (context.mounted) {
                  navigateRoot(
                    context,
                    route: AppRoutes.login,
                    fallbackWidget: const LoginScreen(),
                  );
                }
              }
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MechanicVerificationCard(
              verificationRecord: _verificationRecord,
              isVerified: _isVerified,
              onSubmitted: _refreshVerificationRecord,
            ),
            const SizedBox(height: 16),

            // Workshop Status Card
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.slateBorder),
              ),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: _isOnDuty
                                    ? AppColors.emeraldGps.withAlpha(25)
                                    : AppColors.slateBorder.withAlpha(50),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                _isOnDuty ? Icons.build_circle : Icons.nightlight_round,
                                color: _isOnDuty ? AppColors.emeraldGps : AppColors.slateMuted,
                                size: 24,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          _isOnDuty ? 'ON DUTY' : 'OFF DUTY',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: _isOnDuty ? AppColors.emeraldGps : AppColors.slateMuted,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0.5,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Icon(
                                        _isVerified ? Icons.verified : Icons.hourglass_empty,
                                        color: _isVerified ? AppColors.emeraldGps : const Color(0xFFD97706),
                                        size: 14,
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    workshopAddress,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(color: AppColors.slateMuted, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        tooltip: 'Edit Workshop Profile',
                        onPressed: _openWorkshopProfileEditor,
                        icon: const Icon(
                          Icons.edit_outlined,
                          size: 19,
                          color: AppColors.chassisText,
                        ),
                      ),
                      Switch(
                        value: _isOnDuty,
                        onChanged: _toggleDuty,
                        activeThumbColor: AppColors.emeraldGps,
                      ),
                    ],
                  ),
                  if (_faultSpecializations.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: _faultSpecializations
                            .map(
                              (s) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  s,
                                  style: const TextStyle(
                                    color: AppColors.chassisText,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ],
                  const Divider(color: AppColors.slateBorder, height: 24),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [
                      Expanded(child: _buildMetricCol('Rating', '${rating.toStringAsFixed(1)} avg')),
                      Expanded(child: _buildMetricCol('Completed', '$totalRescues Rescues')),
                      Expanded(child: _buildMetricCol('Status', _isOnDuty ? 'Available' : 'Paused')),
                    ],
                  ),
                ],
              ),
            ),

            if (_locationError != null || _lastLocationSyncAt != null) ...[
              const SizedBox(height: 12),
              _buildLocationStatusBanner(),
            ],

            const SizedBox(height: 20),

            // Vehicle Specializations Selector
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.slateBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: const [
                      Icon(Icons.directions_car, color: AppColors.caliperCrimson, size: 18),
                      SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Vehicle Specializations',
                          style: TextStyle(
                            color: AppColors.chassisText,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Select vehicle classes you are equipped to service. Scoring formula prioritizes matching workshops.',
                    style: TextStyle(color: AppColors.slateMuted, fontSize: 11),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _canonicalCategories.map((cat) {
                      final isSelected = _vehicleSpecializations.contains(cat);
                      return FilterChip(
                        label: Text(
                          cat,
                          style: TextStyle(
                            color: isSelected ? Colors.white : AppColors.chassisText,
                            fontWeight: FontWeight.bold,
                            fontSize: 11.5,
                          ),
                        ),
                        selected: isSelected,
                        onSelected: (_) => _toggleSpecialization(cat),
                        backgroundColor: const Color(0xFFF1F5F9),
                        selectedColor: AppColors.caliperCrimson,
                        checkmarkColor: Colors.white,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                          side: BorderSide(
                            color: isSelected ? AppColors.caliperCrimson : AppColors.slateBorder,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // Earnings & Service History Summary Card
            _buildEarningsSummaryCard(),

            const SizedBox(height: 20),

            // Active Incoming Offer Alert
            if (_activeOffer != null) ...[
              _buildIncomingOfferCard(),
              const SizedBox(height: 20),
            ],

            // Active Rescue Operations
            if (_activeRescue != null) ...[
              _buildActiveRescueCard(),
              const SizedBox(height: 20),
            ],

            if (_activeOffer == null && _activeRescue == null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 24),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.slateBorder),
                ),
                child: Column(
                  children: [
                    Icon(
                      _isOnDuty ? Icons.radar : Icons.power_settings_new,
                      color: _isOnDuty ? AppColors.emeraldGps : AppColors.slateMuted,
                      size: 40,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _isOnDuty ? 'Listening for Roadside Dispatches' : 'Turn On Duty to Receive Calls',
                      style: const TextStyle(
                        color: AppColors.chassisText,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _isOnDuty
                          ? 'When a motorist within 15 km requests assistance for your vehicle specializations, an alert will ring here.'
                          : 'Toggle the switch above to mark your mobile workshop available on the live map.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: AppColors.slateMuted, fontSize: 11),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildIncomingOfferCard() {
    final offer = _activeOffer!;
    final req = offer['service_requests'] as Map<String, dynamic>? ?? {};
    final requestCode = req['request_code'] ?? 'RDX-ALERT';
    final fault = req['fault_type'] ?? 'Emergency Breakdown';
    final address = req['breakdown_address'] ?? 'Dhaka Position';
    final vehicle = req['vehicle_snapshot'] as Map<String, dynamic>? ?? {};
    final vehicleType = vehicle['vehicle_type'] ?? 'Vehicle';
    final plate = vehicle['plate'] ?? 'TBD';

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFFFEF2F2),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.caliperCrimson, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.caliperCrimson,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'INCOMING DISPATCH',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.8,
                  ),
                ),
              ),
              Row(
                children: [
                  const Icon(Icons.timer, color: AppColors.caliperCrimson, size: 16),
                  const SizedBox(width: 4),
                  Text(
                    '$_offerCountdown s',
                    style: const TextStyle(
                      color: AppColors.caliperCrimson,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            fault,
            style: const TextStyle(
              color: AppColors.chassisText,
              fontSize: 17,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Ref: $requestCode • $vehicleType ($plate)',
            style: const TextStyle(color: AppColors.slateMuted, fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              const Icon(Icons.place, color: AppColors.slateMuted, size: 14),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  address,
                  style: const TextStyle(color: AppColors.chassisText, fontSize: 11),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _rejectOffer,
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: AppColors.caliperCrimson),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('DECLINE', style: TextStyle(color: AppColors.caliperCrimson, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _acceptOffer,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.emeraldGps,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  child: const Text('ACCEPT OFFER', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildActiveRescueCard() {
    final rescue = _activeRescue!;
    final requestCode = rescue['request_code'] ?? 'RDX-ACTIVE';
    final status = (rescue['status'] as String?) ?? 'assigned';
    final address = rescue['breakdown_address'] ?? 'Dhaka';
    final fault = rescue['fault_type'] ?? 'Breakdown';
    final vehicle = rescue['vehicle_snapshot'] as Map<String, dynamic>? ?? {};
    final vehicleType = vehicle['vehicle_type'] ?? 'Vehicle';
    final plate = vehicle['plate'] ?? 'TBD';
    final motorist = rescue['motorist'] as Map<String, dynamic>?;
    final motoristName = motorist?['full_name'] as String? ?? 'Motorist';
    // Keeps callback_phone fallback only for historical pre-cutoff rescue rows.
    final motoristPhone = SupabaseService.resolveRescueContactPhone(
      profilePhone: motorist?['phone'] as String?,
      callbackPhone: rescue['callback_phone'] as String?,
    );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.emeraldGps, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.emeraldGps,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text(
                  'ACTIVE RESCUE MISSION',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  status.toUpperCase(),
                  style: const TextStyle(
                    color: AppColors.chassisText,
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '$fault ($requestCode)',
            style: const TextStyle(
              color: AppColors.chassisText,
              fontSize: 16,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Vehicle: $vehicleType • Plate: $plate',
            style: const TextStyle(color: AppColors.slateMuted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          Text(
            'Location: $address',
            style: const TextStyle(color: AppColors.chassisText, fontSize: 12, fontWeight: FontWeight.w600),
          ),
          Builder(
            builder: (context) {
              final targetCoords =
                  GeometryUtils.parsePostgisPoint(rescue['breakdown_location']);
              if (targetCoords == null) return const SizedBox.shrink();
              final destLat = targetCoords.$1;
              final destLng = targetCoords.$2;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 12),
                  Container(
                    height: 170,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.slateBorder),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: FutureBuilder<RoadixRouteResult?>(
                      future: (_lastKnownMechanicLat != null &&
                              _lastKnownMechanicLng != null)
                          ? GeocodingService.fetchDrivingRoute(
                              fromLat: _lastKnownMechanicLat!,
                              fromLng: _lastKnownMechanicLng!,
                              toLat: destLat,
                              toLng: destLng,
                            )
                          : Future.value(null),
                      builder: (context, snapshot) {
                        final routePoints =
                            snapshot.data?.geoPoints ?? const <RoadixGeoPoint>[];
                        return RoadixMapView(
                          initialCenter: RoadixGeoPoint(destLat, destLng),
                          initialZoom: 14.5,
                          breakdownPoint: RoadixGeoPoint(destLat, destLng),
                          mechanicPoint: (_lastKnownMechanicLat != null &&
                                  _lastKnownMechanicLng != null)
                              ? RoadixGeoPoint(
                                  _lastKnownMechanicLat!,
                                  _lastKnownMechanicLng!,
                                )
                              : null,
                          routePoints: routePoints,
                          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
                            Factory<OneSequenceGestureRecognizer>(
                              EagerGestureRecognizer.new,
                            ),
                          },
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 44,
                    child: OutlinedButton.icon(
                      onPressed: () async {
                        final uri = GeocodingService.buildGoogleMapsDirectionsUri(
                          destLat: destLat,
                          destLng: destLng,
                          originLat: _lastKnownMechanicLat,
                          originLng: _lastKnownMechanicLng,
                        );
                        final launched = await launchUrl(
                          uri,
                          mode: LaunchMode.externalApplication,
                        );
                        if (!launched && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Could not open Google Maps directions.'),
                              backgroundColor: AppColors.crimsonHover,
                            ),
                          );
                        }
                      },
                      icon: const Icon(Icons.directions, size: 17),
                      label: const Text('Navigate in Google Maps'),
                    ),
                  ),
                ],
              );
            },
          ),
          if (motoristPhone.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.slateBorder),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        motoristName,
                        style: const TextStyle(
                          color: AppColors.chassisText,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        PhoneUtils.formatForDisplay(motoristPhone),
                        style: const TextStyle(
                          color: AppColors.slateMuted,
                          fontSize: 10,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final ok = await PhoneUtils.launchCall(motoristPhone);
                      if (!ok && mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Could not open phone dialer for $motoristPhone.'),
                            backgroundColor: AppColors.caliperCrimson,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.phone, size: 14, color: Colors.white),
                    label: const Text('CALL', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.emeraldGps,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),

          // Contextual State Progression Button
          _buildProgressionAction(status),
        ],
      ),
    );
  }

  Widget _buildProgressionAction(String status) {
    switch (status) {
      case 'assigned':
        return SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton.icon(
            onPressed: () => _advanceRescueStatus('en_route'),
            icon: const Icon(Icons.navigation, color: Colors.white, size: 18),
            label: const Text('START EN ROUTE TO SCENE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.emeraldGps),
          ),
        );
      case 'en_route':
        return SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton.icon(
            onPressed: () => _advanceRescueStatus('arrived'),
            icon: const Icon(Icons.place, color: Colors.white, size: 18),
            label: const Text('MARK ARRIVED ON SCENE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.emeraldDark),
          ),
        );
      case 'arrived':
        return SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton.icon(
            onPressed: () => _advanceRescueStatus('diagnosing'),
            icon: const Icon(Icons.search, color: Colors.white, size: 18),
            label: const Text('BEGIN DIAGNOSIS & INSPECTION', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.emeraldGps),
          ),
        );
      case 'diagnosing':
        return SizedBox(
          width: double.infinity,
          height: 46,
          child: ElevatedButton.icon(
            onPressed: _openQuotationBuilder,
            icon: const Icon(Icons.request_quote, color: Colors.white, size: 18),
            label: const Text('CREATE & SEND QUOTATION', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.caliperCrimson),
          ),
        );
      case 'quote_pending':
        return Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.caliperCrimson),
              ),
              SizedBox(width: 10),
              Text(
                'Quotation Sent — Awaiting Motorist Approval',
                style: TextStyle(color: AppColors.chassisText, fontSize: 11.5, fontWeight: FontWeight.bold),
              ),
            ],
          ),
        );
      case 'servicing':
        return SizedBox(
          width: double.infinity,
          height: 48,
          child: ElevatedButton.icon(
            onPressed: () => _advanceRescueStatus('completed'),
            icon: const Icon(Icons.check_circle, color: Colors.white, size: 18),
            label: const Text('FINISH SERVICE & COMPLETE RESCUE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.emeraldDark),
          ),
        );
      case 'completed':
        return const Center(
          child: Text(
            'Rescue Completed! Motorist will complete payment.',
            style: TextStyle(color: AppColors.emeraldDark, fontWeight: FontWeight.bold),
          ),
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildLocationStatusBanner() {
    final hasError = _locationError != null;
    final syncTime = _lastLocationSyncAt;
    final syncLabel = syncTime != null
        ? 'Live GPS synced (${syncTime.hour.toString().padLeft(2, '0')}:${syncTime.minute.toString().padLeft(2, '0')})'
        : 'Live GPS ready';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: hasError ? AppColors.crimsonLight : AppColors.emeraldLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasError ? AppColors.crimsonBorder : AppColors.emeraldDark,
        ),
      ),
      child: Row(
        children: [
          Icon(
            hasError ? Icons.gps_off : Icons.gps_fixed,
            color: hasError ? AppColors.crimsonHover : AppColors.emeraldDark,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hasError ? _locationError! : syncLabel,
              style: TextStyle(
                color: hasError ? AppColors.crimsonHover : AppColors.emeraldDark,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          if (hasError)
            TextButton(
              onPressed: _locationPermissionDeniedForever
                  ? () => Geolocator.openAppSettings()
                  : () => _pushCurrentLocation(requestIfDenied: true),
              child: Text(
                _locationPermissionDeniedForever ? 'Settings' : 'Retry',
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEarningsSummaryCard() {
    final summary = MechanicEarningsSummary.fromHistory(_serviceHistory);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.slateBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Earnings & Service History',
                  style: TextStyle(
                    color: AppColors.chassisText,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '৳${summary.totalEarned.toStringAsFixed(0)} settled • ${summary.completedCount} completed',
                  style: const TextStyle(
                    color: AppColors.emeraldDark,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          OutlinedButton.icon(
            onPressed: _openEarningsHistorySheet,
            icon: const Icon(Icons.receipt_long, size: 16),
            label: const Text('History'),
          ),
        ],
      ),
    );
  }

  Widget _buildMetricCol(String label, String value) {
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value, style: const TextStyle(color: AppColors.chassisText, fontSize: 13, fontWeight: FontWeight.w900)),
        ),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label, style: const TextStyle(color: AppColors.slateMuted, fontSize: 10)),
        ),
      ],
    );
  }
}
