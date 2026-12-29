import 'dart:async';
import 'package:flutter/material.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../core/errors/error_formatter.dart';
import '../../../../core/models/geo_point.dart';
import '../../../../core/network/supabase_service.dart';
import '../../../../core/services/geocoding_service.dart';
import '../../../../core/utils/geometry_utils.dart';
import '../../../../core/utils/phone_utils.dart';
import '../../../../shared/widgets/roadix_map_view.dart';
import '../../../../shared/widgets/vehicle_illustration.dart';
import '../widgets/dispatch_quotation_sheet.dart';
import '../widgets/dispatch_radar_view.dart';
import '../widgets/dispatch_review_dialog.dart';
import '../widgets/dispatch_settlement_sheet.dart';

class DispatchScreen extends StatefulWidget {
  final String selectedFault;
  final String vehicleType;
  final String licensePlate;
  final List<String> symptoms;
  final bool isHighPriority;
  final double breakdownLat;
  final double breakdownLng;
  final String breakdownAddress;
  final String diagnosticNotes;
  final List<String> photoUrls;
  final String? existingRequestId;
  final SupabaseService? supabaseService;
  final int? totalDispatchTimeoutSecondsOverride;

  const DispatchScreen({
    super.key,
    required this.selectedFault,
    required this.vehicleType,
    required this.licensePlate,
    required this.symptoms,
    required this.isHighPriority,
    this.breakdownLat = 23.8759,
    this.breakdownLng = 90.3795,
    this.breakdownAddress = 'Dhaka Region • Roadside Position',
    this.diagnosticNotes = '',
    this.photoUrls = const [],
    this.existingRequestId,
    this.supabaseService,
    this.totalDispatchTimeoutSecondsOverride,
  });

  @override
  State<DispatchScreen> createState() => _DispatchScreenState();
}

enum DispatchPhase {
  submitting,
  searching,
  offered,
  assigned,
  exhausted,
  cancelled,
  error,
}

class _DispatchScreenState extends State<DispatchScreen>
    with SingleTickerProviderStateMixin {
  DispatchPhase _phase = DispatchPhase.submitting;
  late AnimationController _sonarController;

  String? _requestId;
  String? _requestCode;
  double _searchRadiusKm = 5.0;
  int _offerCountdown = 45;
  Timer? _countdownTimer;
  Timer? _pollTimer;
  Timer? _totalDispatchTimer;
  int _totalSearchSecondsElapsed = 0;
  int _activeOfferRetries = 0;
  static const int maxTotalDispatchTimeoutSeconds = 180;
  List<RoadixGeoPoint> _routeGeometry = const [];
  double? _routeDistanceKm;
  int? _routeDurationMins;
  double? _lastRoutedMechLat;
  double? _lastRoutedMechLng;

  String? _assignedMechanicId;
  Map<String, dynamic>? _assignedMechanic;
  String? _candidateWorkshopName;
  String? _errorMessage;

  String _currentServiceStatus = 'searching';
  Map<String, dynamic>? _activeQuotation;
  Map<String, dynamic>? _acceptedQuotation;
  bool _paymentDone = false;
  bool _isPollingRequest = false;
  bool _isPollingAssigned = false;
  StreamSubscription? _statusSubscription;
  StreamSubscription? _searchingStatusSubscription;
  Timer? _assignedPollTimer;
  Timer? _offerRetryTimer;

  RoadixMapController? _assignedMapController;
  double? _mechanicLat;
  double? _mechanicLng;
  Timer? _mechanicTelemetryTimer;

  late final SupabaseService _supabaseService =
      widget.supabaseService ?? SupabaseService();
  late double _resolvedBreakdownLat;
  late double _resolvedBreakdownLng;
  late String _resolvedBreakdownAddress;
  List<Map<String, dynamic>> _fallbackWorkshops = [];
  bool _isLoadingFallbackWorkshops = false;

  @override
  void initState() {
    super.initState();
    _resolvedBreakdownLat = widget.breakdownLat;
    _resolvedBreakdownLng = widget.breakdownLng;
    _resolvedBreakdownAddress = widget.breakdownAddress;
    _sonarController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();

    if (widget.existingRequestId != null) {
      _requestId = widget.existingRequestId;
      _isResumedInFlight = true;
      _resumeExistingRequest();
    } else {
      _createAndDispatch();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sonarController.stop();
    }
  }

  @override
  void dispose() {
    _sonarController.dispose();
    _stopTimers();
    _assignedPollTimer?.cancel();
    _mechanicTelemetryTimer?.cancel();
    _statusSubscription?.cancel();
    _searchingStatusSubscription?.cancel();
    _assignedMapController = null;
    super.dispose();
  }

  void _hydrateBreakdownLocation(Map<String, dynamic> req) {
    final coords = GeometryUtils.parsePostgisPoint(req['breakdown_location']);
    if (coords != null) {
      _resolvedBreakdownLat = coords.$1;
      _resolvedBreakdownLng = coords.$2;
    }
    final addr = req['breakdown_address']?.toString().trim();
    if (addr != null && addr.isNotEmpty) {
      _resolvedBreakdownAddress = addr;
    }
  }

  String get _formattedSearchLocation {
    final addr = _resolvedBreakdownAddress.trim();
    final coordStr =
        '(${_resolvedBreakdownLat.toStringAsFixed(4)}° N, ${_resolvedBreakdownLng.toStringAsFixed(4)}° E)';
    if (addr.contains('•') || addr.startsWith('Roadside Position')) {
      final match = RegExp(r'^([A-Za-z\s]+ Region)\s*•').firstMatch(addr);
      final region = match?.group(1)?.trim();
      if (region != null && region.isNotEmpty) {
        return 'your roadside location in $region $coordStr';
      }
      return 'your roadside location $coordStr';
    }
    return addr;
  }

  // --------------------------------------------------------------------------
  // DISPATCH ENGINE INTEGRATION
  // --------------------------------------------------------------------------

  bool _isResumedInFlight = false;

  Future<void> _createAndDispatch() async {
    setState(() {
      _phase = DispatchPhase.submitting;
      _errorMessage = null;
    });

    try {
      // Guard against duplicate active requests: check if in-flight active request exists
      final existing = await _supabaseService.getActiveServiceRequest();
      if (existing != null && mounted) {
        final existingStatus = existing['status'] as String?;
        if (existingStatus == 'searching' ||
            existingStatus == 'assigned' ||
            existingStatus == 'en_route' ||
            existingStatus == 'arrived' ||
            existingStatus == 'diagnosing' ||
            existingStatus == 'quote_pending' ||
            existingStatus == 'servicing') {
          _requestId = existing['id'] as String?;
          _isResumedInFlight = (existingStatus == 'searching');
          await _resumeExistingRequest();
          return;
        }
      }

      await _createNewDispatch();
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = DispatchPhase.error;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  Future<void> _createNewDispatch() async {
    try {
      final result = await _supabaseService.createServiceRequest(
        breakdownLat: _resolvedBreakdownLat,
        breakdownLng: _resolvedBreakdownLng,
        breakdownAddress: _resolvedBreakdownAddress,
        vehicleType: widget.vehicleType,
        licensePlate: widget.licensePlate,
        faultType: widget.selectedFault,
        symptoms: widget.symptoms,
        diagnosticNotes: widget.diagnosticNotes,
        photoUrls: widget.photoUrls,
        isHighPriority: widget.isHighPriority,
      );

      _requestId = result['id'] as String?;
      _requestCode = result['request_code'] as String?;
      if (result['search_radius_km'] != null) {
        _searchRadiusKm = (result['search_radius_km'] as num).toDouble();
      }

      if (_requestId != null && mounted) {
        _startTotalDispatchTimer();
        _startSearchingStatusMonitoring();
        await _dispatchNextCandidate();
      }
    } catch (_) {
      rethrow;
    }
  }

  void _startTotalDispatchTimer() {
    _totalDispatchTimer?.cancel();
    _totalSearchSecondsElapsed = 0;
    final maxSeconds = widget.totalDispatchTimeoutSecondsOverride ??
        maxTotalDispatchTimeoutSeconds;
    _totalDispatchTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted) {
        setState(() {
          _totalSearchSecondsElapsed++;
        });
      } else {
        _totalSearchSecondsElapsed++;
      }
      if (_totalSearchSecondsElapsed >= maxSeconds) {
        timer.cancel();
        if (_phase == DispatchPhase.searching ||
            _phase == DispatchPhase.offered) {
          _enterExhaustedState(
            reason: 'Dispatch search timed out after $maxSeconds seconds',
          );
        }
      }
    });
  }

  Future<void> _enterExhaustedState({required String reason}) async {
    _stopTimers();
    if (mounted) {
      setState(() => _phase = DispatchPhase.exhausted);
    }
    if (_requestId != null) {
      try {
        await _supabaseService.cancelServiceRequest(
          _requestId!,
          reason: reason,
        );
      } catch (_) {}
    }
    await _loadExhaustedFallbackWorkshops();
  }

  Future<void> _loadExhaustedFallbackWorkshops() async {
    if (!mounted) return;
    setState(() => _isLoadingFallbackWorkshops = true);
    final results = <Map<String, dynamic>>[];
    try {
      final workshops = await _supabaseService.listNearbyVerifiedWorkshops(
        lat: _resolvedBreakdownLat,
        lng: _resolvedBreakdownLng,
      );
      for (final w in workshops) {
        final name = w['workshop_name']?.toString().trim();
        if (name == null || name.isEmpty) continue;
        results.add({
          'name': name,
          'address': w['workshop_address']?.toString() ?? 'Verified Workshop',
          'distance_km': (w['distance_km'] as num?)?.toDouble(),
          'is_on_duty': w['is_on_duty'] == true,
          'verified': true,
        });
      }
    } catch (_) {}
    if (results.isEmpty) {
      try {
        final places = await GeocodingService.searchNearbyPlaces(
          lat: _resolvedBreakdownLat,
          lng: _resolvedBreakdownLng,
        );
        for (final p in places.where((e) => e.category == 'Workshop').take(4)) {
          results.add({
            'name': p.name,
            'address': p.address,
            'distance_km': p.distanceKm,
            'is_on_duty': false,
            'verified': false,
          });
        }
      } catch (_) {}
    }
    if (mounted) {
      setState(() {
        _fallbackWorkshops = results.take(4).toList();
        _isLoadingFallbackWorkshops = false;
      });
    }
  }

  String _formatDuration(int seconds) {
    final mins = (seconds ~/ 60).toString().padLeft(2, '0');
    final secs = (seconds % 60).toString().padLeft(2, '0');
    return '$mins:$secs';
  }

  Future<void> _cancelAndStartFresh() async {
    _stopTimers();
    if (_requestId != null) {
      try {
        await _supabaseService.cancelServiceRequest(
          _requestId!,
          reason: 'User cancelled prior search to start fresh dispatch',
        );
      } catch (_) {}
    }
    _requestId = null;
    _requestCode = null;
    _isResumedInFlight = false;
    await _createNewDispatch();
  }

  Future<void> _resumeExistingRequest() async {
    setState(() {
      _phase = DispatchPhase.searching;
      _errorMessage = null;
    });

    try {
      final req = await _supabaseService.getServiceRequest(_requestId!);
      if (req == null) {
        throw Exception('Service request not found.');
      }

      _requestCode = req['request_code'] as String?;
      if (req['search_radius_km'] != null) {
        _searchRadiusKm = (req['search_radius_km'] as num).toDouble();
      }
      _hydrateBreakdownLocation(req);

      final status = req['status'] as String?;
      _isResumedInFlight = (status == 'searching');

      if (status == 'assigned' ||
          status == 'en_route' ||
          status == 'arrived' ||
          status == 'diagnosing' ||
          status == 'quote_pending' ||
          status == 'servicing' ||
          status == 'completed') {
        final mechanicId = req['mechanic_id'] as String?;
        if (mechanicId != null) {
          await _onMechanicAssigned(mechanicId, initialStatus: status);
          return;
        }
      }

      if (status == 'searching') {
        _startTotalDispatchTimer();
        _startSearchingStatusMonitoring();
        final activeStatus =
            await _supabaseService.getActiveDispatchStatus(_requestId!);
        if (activeStatus != null &&
            activeStatus['has_active_offer'] == true &&
            mounted) {
          _candidateWorkshopName =
              activeStatus['workshop_name'] as String?;
          if (activeStatus['search_radius_km'] != null) {
            _searchRadiusKm =
                (activeStatus['search_radius_km'] as num).toDouble();
          }
          final remaining =
              (activeStatus['remaining_seconds'] as num?)?.toInt() ?? 45;
          setState(() {
            _phase = DispatchPhase.offered;
            _offerCountdown = remaining.clamp(1, 45);
          });
          _startOfferTimers();
          return;
        }
        await _dispatchNextCandidate();
      } else if (status == 'cancelled' && mounted) {
        setState(() => _phase = DispatchPhase.cancelled);
      } else if (mounted) {
        setState(() {
          _phase = DispatchPhase.error;
          _errorMessage = 'Unexpected request state: ${status ?? 'unknown'}.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = DispatchPhase.error;
          _errorMessage = e.toString().replaceAll('Exception: ', '');
        });
      }
    }
  }

  Future<void> _dispatchNextCandidate() async {
    if (_requestId == null) return;
    _countdownTimer?.cancel();
    _pollTimer?.cancel();

    if (mounted) {
      setState(() {
        _phase = DispatchPhase.searching;
      });
    }

    try {
      final result = await _supabaseService.dispatchNextCandidate(_requestId!);
      final status = result['status'] as String?;
      _activeOfferRetries = 0; // Reset counter on valid call

      if (status == 'offered') {
        _candidateWorkshopName = result['workshop_name'] as String?;
        if (result['search_radius_km'] != null) {
          _searchRadiusKm = (result['search_radius_km'] as num).toDouble();
        }

        if (mounted) {
          setState(() {
            _phase = DispatchPhase.offered;
            _offerCountdown = 45;
          });
          _startOfferTimers();
        }
      } else if (status == 'exhausted') {
        final canExpand = result['can_expand'] as bool? ?? false;
        if (canExpand) {
          final newRadius =
              await _supabaseService.expandDispatchRadius(_requestId!);
          if (mounted) {
            setState(() => _searchRadiusKm = newRadius);
            await _dispatchNextCandidate();
          }
        } else {
          await _enterExhaustedState(
            reason: 'All mechanics within 15 km exhausted',
          );
        }
      }
    } catch (e) {
      final errStr = e.toString();
      if (errStr.contains('already active')) {
        // Backend offer is still expiring; limit retries with progressive delay
        _activeOfferRetries++;
        if (_activeOfferRetries <= 3) {
          await Future.delayed(Duration(seconds: _activeOfferRetries * 2));
          if (mounted && (_phase == DispatchPhase.offered || _phase == DispatchPhase.searching)) {
            await _dispatchNextCandidate();
            return;
          }
        } else {
          // Sync remaining countdown from server if possible; never leave countdown at <= 1
          final activeStatus = _requestId != null
              ? await _supabaseService.getActiveDispatchStatus(_requestId!)
              : null;
          final serverRemaining =
              (activeStatus?['remaining_seconds'] as num?)?.toInt() ?? 0;
          if (mounted) {
            setState(() {
              _phase = DispatchPhase.offered;
              _offerCountdown =
                  serverRemaining > 0 ? serverRemaining.clamp(5, 45) : 15;
            });
            _startOfferTimers();
            return;
          }
        }
      }
      if (mounted) {
        setState(() {
          _phase = DispatchPhase.error;
          _errorMessage = errStr.replaceAll('Exception: ', '');
        });
      }
    }
  }

  void _startSearchingStatusMonitoring() {
    _searchingStatusSubscription?.cancel();
    if (_requestId == null) return;
    _searchingStatusSubscription =
        _supabaseService.streamServiceRequest(_requestId!).listen(
      (list) async {
        if (!mounted || list.isEmpty) return;
        final req = list.first;
        _hydrateBreakdownLocation(req);
        final st = req['status'] as String?;
        if (st == 'cancelled') {
          _stopTimers();
          if (mounted) setState(() => _phase = DispatchPhase.cancelled);
          return;
        }
        if (st == 'assigned' ||
            st == 'en_route' ||
            st == 'arrived' ||
            st == 'diagnosing' ||
            st == 'quote_pending' ||
            st == 'servicing' ||
            st == 'completed') {
          _stopTimers();
          final mechanicId = req['mechanic_id'] as String?;
          if (mechanicId != null && mounted) {
            await _onMechanicAssigned(mechanicId, initialStatus: st);
          }
        }
      },
      onError: (_) {},
    );
  }

  void _startOfferTimers() {
    _countdownTimer?.cancel();
    _pollTimer?.cancel();

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_offerCountdown > 1) {
        if (mounted) {
          setState(() => _offerCountdown--);
        }
      } else {
        timer.cancel();
        // 1-second buffer ensures backend server clock has passed expiration before calling next candidate
        _offerRetryTimer?.cancel();
        _offerRetryTimer = Timer(const Duration(seconds: 1), () {
          if (mounted && _phase == DispatchPhase.offered) {
            _dispatchNextCandidate();
          }
        });
      }
    });

    // Check request status and offer status every 2.5 seconds to detect mechanic acceptance or decline
    _pollTimer = Timer.periodic(const Duration(milliseconds: 2500), (_) async {
      if (_requestId == null || _isPollingRequest || !mounted) return;
      _isPollingRequest = true;
      try {
        final req = await _supabaseService.getServiceRequest(_requestId!);
        if (!mounted) return;
        if (req != null) {
          _hydrateBreakdownLocation(req);
          final st = req['status'] as String?;
          if (st == 'cancelled') {
            _stopTimers();
            setState(() => _phase = DispatchPhase.cancelled);
            return;
          }
          if (st == 'assigned' ||
              st == 'en_route' ||
              st == 'arrived' ||
              st == 'diagnosing' ||
              st == 'quote_pending' ||
              st == 'servicing' ||
              st == 'completed') {
            _stopTimers();
            final mechanicId = req['mechanic_id'] as String?;
            if (mechanicId != null) {
              await _onMechanicAssigned(mechanicId, initialStatus: st);
              return;
            }
          }
        }

        // Check if offer was declined/rejected by the mechanic
        if (_phase == DispatchPhase.offered) {
          final latestOffer =
              await _supabaseService.getLatestOfferForRequest(_requestId!);
          if (!mounted) return;
          if (latestOffer != null) {
            final offerStatus = latestOffer['status'] as String?;
            if (offerStatus == 'rejected' ||
                offerStatus == 'declined' ||
                offerStatus == 'timed_out') {
              _countdownTimer?.cancel();
              _pollTimer?.cancel();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Technician unavailable. Searching next nearby workshop...',
                  ),
                  duration: Duration(seconds: 2),
                ),
              );
              await _dispatchNextCandidate();
            }
          }
        }
      } finally {
        _isPollingRequest = false;
      }
    });
  }

  void _stopTimers() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _totalDispatchTimer?.cancel();
    _totalDispatchTimer = null;
    _offerRetryTimer?.cancel();
    _offerRetryTimer = null;
    _searchingStatusSubscription?.cancel();
    _searchingStatusSubscription = null;
  }

  Future<void> _onMechanicAssigned(String mechanicId, {String? initialStatus}) async {
    _stopTimers();
    _assignedMechanicId = mechanicId;
    _currentServiceStatus = initialStatus ?? 'assigned';
    final mechanic = await _supabaseService.getAssignedMechanic(mechanicId);
    if (mounted) {
      setState(() {
        _assignedMechanic = mechanic;
        _phase = DispatchPhase.assigned;
        if (mechanic != null) {
          _mechanicLat = (mechanic['mechanic_lat'] as num?)?.toDouble() ??
              (mechanic['latitude'] as num?)?.toDouble();
          _mechanicLng = (mechanic['mechanic_lng'] as num?)?.toDouble() ??
              (mechanic['longitude'] as num?)?.toDouble();
        }
      });
      _startStatusMonitoring();
      _startTelemetryTracking();
      _syncMapVisuals();
    }
  }

  void _startTelemetryTracking() {
    _mechanicTelemetryTimer?.cancel();
    _mechanicTelemetryTimer =
        Timer.periodic(const Duration(seconds: 10), (_) async {
      if (_assignedMechanicId == null || !mounted) return;
      final coords =
          await _supabaseService.getMechanicCoordinates(_assignedMechanicId!);
      if (coords != null && mounted) {
        setState(() {
          _mechanicLat = coords.$1;
          _mechanicLng = coords.$2;
        });
        _syncMapVisuals();
      }
    });
  }

  Future<void> _syncMapVisuals() async {
    if (_mechanicLat == null || _mechanicLng == null) return;
    final mechPos = RoadixGeoPoint(_mechanicLat!, _mechanicLng!);

    final shouldFetchRoute = _routeGeometry.isEmpty ||
        _lastRoutedMechLat == null ||
        _lastRoutedMechLng == null ||
        (mechPos.latitude - _lastRoutedMechLat!).abs() > 0.001 ||
        (mechPos.longitude - _lastRoutedMechLng!).abs() > 0.001;

    if (!shouldFetchRoute) return;

    _lastRoutedMechLat = mechPos.latitude;
    _lastRoutedMechLng = mechPos.longitude;
    try {
      final routeResult = await GeocodingService.fetchDrivingRoute(
        fromLat: mechPos.latitude,
        fromLng: mechPos.longitude,
        toLat: _resolvedBreakdownLat,
        toLng: _resolvedBreakdownLng,
      );
      if (mounted) {
        setState(() {
          _routeGeometry = routeResult.geoPoints;
          _routeDistanceKm = routeResult.distanceKm;
          _routeDurationMins = routeResult.durationMinutes;
        });
      }
    } catch (_) {}
  }

  void _startStatusMonitoring() {
    _statusSubscription?.cancel();
    _assignedPollTimer?.cancel();

    if (_requestId == null) return;

    // Realtime channel stream
    _statusSubscription = _supabaseService.streamServiceRequest(_requestId!).listen(
      (list) async {
        if (!mounted || list.isEmpty) return;
        final req = list.first;
        final status = req['status'] as String?;
        if (status != null && status != _currentServiceStatus) {
          _handleStatusTransition(status);
        }
      },
      onError: (e) {
        // Realtime stream error handled gracefully; fallback polling continues
      },
    );

    // Fallback polling every 3 seconds
    _assignedPollTimer = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (_requestId == null || _isPollingAssigned || !mounted) return;
      _isPollingAssigned = true;
      try {
        final req = await _supabaseService.getServiceRequest(_requestId!);
        if (!mounted || req == null) return;
        final status = req['status'] as String?;
        if (status != null && status != _currentServiceStatus) {
          _handleStatusTransition(status);
        }
      } finally {
        _isPollingAssigned = false;
      }
    });
  }

  Future<void> _handleStatusTransition(String newStatus) async {
    if (!mounted) return;
    setState(() => _currentServiceStatus = newStatus);

    if (newStatus == 'quote_pending') {
      final quote = await _supabaseService.getQuotationForRequest(_requestId!);
      if (mounted && quote != null && quote['status'] == 'pending') {
        setState(() => _activeQuotation = quote);
        _showQuotationReviewSheet();
      }
    } else if (newStatus == 'completed' && !_paymentDone) {
      if (mounted) {
        _showDigitalInvoiceAndPaymentSheet();
      }
    }
  }

  void _showQuotationReviewSheet() {
    if (_activeQuotation == null) return;
    final messenger = ScaffoldMessenger.of(context);
    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DispatchQuotationSheet(
        quotation: _activeQuotation!,
        onReject: (quoteId) async {
          try {
            await _supabaseService.respondToQuotation(
              quotationId: quoteId,
              decision: 'rejected',
            );
            if (ctx.mounted) Navigator.pop(ctx);
            if (!mounted) return;
            setState(() {
              _activeQuotation = null;
              _currentServiceStatus = 'diagnosing';
            });
            messenger.showSnackBar(
              const SnackBar(
                content: Text(
                  'Quotation rejected. Technician will revise the estimate.',
                ),
                backgroundColor: AppColors.crimsonHover,
              ),
            );
          } catch (e) {
            messenger.showSnackBar(
              SnackBar(
                content: Text('Could not reject quotation: ${ErrorFormatter.format(e)}'),
                backgroundColor: AppColors.crimsonHover,
              ),
            );
          }
        },
        onApprove: (quoteId) async {
          try {
            await _supabaseService.respondToQuotation(
              quotationId: quoteId,
              decision: 'accepted',
            );
            if (ctx.mounted) Navigator.pop(ctx);
            if (!mounted) return;
            setState(() {
              _acceptedQuotation = _activeQuotation;
              _activeQuotation = null;
              _currentServiceStatus = 'servicing';
            });
            messenger.showSnackBar(
              const SnackBar(
                content: Text(
                  'Quotation approved! Technician has commenced work.',
                ),
                backgroundColor: AppColors.emeraldDark,
              ),
            );
          } catch (e) {
            messenger.showSnackBar(
              SnackBar(
                content: Text('Could not approve quotation: ${ErrorFormatter.format(e)}'),
                backgroundColor: AppColors.crimsonHover,
              ),
            );
          }
        },
      ),
    );
  }

  Future<void> _showDigitalInvoiceAndPaymentSheet() async {
    var quoteSource = _activeQuotation ?? _acceptedQuotation;
    if (quoteSource == null && _requestId != null) {
      final q = await _supabaseService.getQuotationForRequest(_requestId!);
      if (mounted && q != null) {
        setState(() => _acceptedQuotation = q);
        quoteSource = q;
      }
    }

    final profile = await _supabaseService.getProfile();
    final authUser = _supabaseService.currentUser;
    final profileName = profile?['full_name']?.toString().trim() ?? '';
    final metaName = authUser?.userMetadata?['full_name']?.toString().trim() ?? '';
    final customerName = profileName.isNotEmpty ? profileName : metaName;
    final profilePhone = profile?['phone']?.toString().trim() ?? '';
    final authPhone = authUser?.phone?.trim() ?? '';
    final customerPhone = profilePhone.isNotEmpty ? profilePhone : authPhone;
    final customerEmail = authUser?.email?.trim() ?? '';

    if (!mounted || _requestId == null) return;
    final messenger = ScaffoldMessenger.of(context);

    showModalBottomSheet(
      context: context,
      isDismissible: false,
      enableDrag: false,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DispatchSettlementSheet(
        requestId: _requestId!,
        requestCode: _requestCode ?? 'RDX-SERVICE',
        quotation: quoteSource,
        vehicleType: widget.vehicleType,
        licensePlate: widget.licensePlate,
        assignedMechanic: _assignedMechanic,
        customerName: customerName,
        customerPhone: customerPhone,
        customerEmail: customerEmail,
        onCashSettled: () {
          if (!mounted) return;
          setState(() {
            _paymentDone = true;
            _currentServiceStatus = 'completed';
          });
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Cash settlement recorded.'),
              backgroundColor: AppColors.emeraldDark,
            ),
          );
          _showRatingDialog();
        },
        onSslcommerzSettled: () {
          if (!mounted) return;
          setState(() {
            _paymentDone = true;
            _currentServiceStatus = 'completed';
          });
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Payment verified and settled via SSLCommerz.'),
              backgroundColor: AppColors.emeraldDark,
            ),
          );
          _showRatingDialog();
        },
        onAamarPaySettled: () {
          if (!mounted) return;
          setState(() {
            _paymentDone = true;
            _currentServiceStatus = 'completed';
          });
          messenger.showSnackBar(
            const SnackBar(
              content: Text('Payment verified and settled via aamarPay.'),
              backgroundColor: AppColors.emeraldDark,
            ),
          );
          _showRatingDialog();
        },
        onPendingIpn: () {
          messenger.showSnackBar(
            const SnackBar(
              content: Text(
                'Payment submitted; awaiting server payment confirmation.',
              ),
              backgroundColor: AppColors.amberDark,
            ),
          );
        },
      ),
    );
  }

  void _showRatingDialog() {
    final messenger = ScaffoldMessenger.of(context);
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => DispatchReviewDialog(
        onLater: () {
          final nav = Navigator.of(context);
          Navigator.pop(ctx);
          if (mounted) nav.popUntil((route) => route.isFirst);
        },
        onSubmit: (rating, comment) async {
          final nav = Navigator.of(context);
          try {
            if (_requestId != null && _assignedMechanicId != null) {
              await _supabaseService.submitReview(
                requestId: _requestId!,
                mechanicId: _assignedMechanicId!,
                rating: rating,
                comment: comment,
              );
            }
            if (ctx.mounted) Navigator.pop(ctx);
            if (mounted) {
              messenger.showSnackBar(
                const SnackBar(
                  content: Text('Thank you! Your rating has been recorded.'),
                  backgroundColor: AppColors.emeraldDark,
                ),
              );
              nav.popUntil((route) => route.isFirst);
            }
          } catch (e) {
            messenger.showSnackBar(
              SnackBar(
                content: Text('Could not submit rating: ${ErrorFormatter.format(e)}'),
                backgroundColor: AppColors.crimsonHover,
              ),
            );
          }
        },
      ),
    );
  }

  Future<void> _cancelSearch() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cancel Request?', style: TextStyle(fontWeight: FontWeight.w800)),
        content: const Text(
          'Are you sure you want to cancel this emergency breakdown request?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('NO, WAIT'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.caliperCrimson),
            child: const Text('YES, CANCEL', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      _stopTimers();
      if (_requestId != null) {
        try {
          await _supabaseService.cancelServiceRequest(_requestId!);
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _phase = DispatchPhase.cancelled);
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    }
  }

  // --------------------------------------------------------------------------
  // UI PRESENTATION
  // --------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.porcelainBg,
      body: SafeArea(
        child: Column(
          children: [
            // Top App Bar
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    icon: const Icon(Icons.arrow_back,
                        color: AppColors.chassisText),
                    onPressed: () {
                      if (_phase == DispatchPhase.searching ||
                          _phase == DispatchPhase.offered) {
                        _cancelSearch();
                      } else {
                        Navigator.of(context).pop();
                      }
                    },
                  ),
                  Flexible(
                    child: Text(
                      _phase == DispatchPhase.assigned
                          ? 'Rescue Active'
                          : (_phase == DispatchPhase.exhausted
                              ? 'Search Exhausted'
                              : 'Locating Mechanics'),
                      style: const TextStyle(
                        color: AppColors.chassisText,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: widget.isHighPriority
                          ? AppColors.crimsonLight
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      widget.isHighPriority ? 'PRIORITY' : 'STANDBY',
                      style: TextStyle(
                        color: widget.isHighPriority
                            ? AppColors.caliperCrimson
                            : AppColors.slateMuted,
                        fontSize: 9,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Step Progress Indicator
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 24.0, vertical: 2.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'STEP 4 OF 4',
                        style: TextStyle(
                          color: AppColors.caliperCrimson,
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.8,
                        ),
                      ),
                      Flexible(
                        child: Text(
                          _requestCode != null
                              ? 'REF: $_requestCode'
                              : 'DISPATCH & TELEMETRY',
                          style: const TextStyle(
                            color: AppColors.slateMuted,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.5,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Stack(
                    children: [
                      Container(
                        height: 4,
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: AppColors.slateBorder,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      FractionallySizedBox(
                        widthFactor: 1.0,
                        child: Container(
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.caliperCrimson,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Main Body by Phase
            Expanded(
              child: _buildPhaseContent(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhaseContent() {
    switch (_phase) {
      case DispatchPhase.submitting:
      case DispatchPhase.searching:
      case DispatchPhase.offered:
        return _buildSearchingView();
      case DispatchPhase.assigned:
        return _buildAssignedView();
      case DispatchPhase.exhausted:
        return _buildExhaustedView();
      case DispatchPhase.error:
        return _buildErrorView();
      case DispatchPhase.cancelled:
        return _buildCancelledView();
    }
  }

  Widget _buildSearchingView() {
    final isOffered = _phase == DispatchPhase.offered;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // In-flight active request notice banner
            if (_isResumedInFlight) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 16),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF3C7),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFF59E0B)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.info_outline, color: Color(0xFFB45309), size: 18),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Active Search Resumed (${_requestCode ?? 'RDX'})',
                            style: const TextStyle(
                              color: Color(0xFF92400E),
                              fontWeight: FontWeight.w800,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'An ongoing dispatch was found. You can resume or start fresh.',
                            style: TextStyle(color: Color(0xFFB45309), fontSize: 10),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _cancelAndStartFresh,
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        backgroundColor: AppColors.caliperCrimson,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text(
                        'Start Fresh',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            // Requirement 1: Active Visible Elapsed Search Timer Badge & Linear Progress Bar
            Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.cardWhite,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AppColors.slateBorder),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(8),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(5),
                        decoration: const BoxDecoration(
                          color: AppColors.crimsonLight,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.timer_outlined,
                          size: 14,
                          color: AppColors.caliperCrimson,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: Text(
                          'Time: ${_formatDuration(_totalSearchSecondsElapsed)} / ${_formatDuration(maxTotalDispatchTimeoutSeconds)}',
                          style: const TextStyle(
                            color: AppColors.chassisText,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            fontFamily: 'monospace',
                            letterSpacing: 0.3,
                          ),
                          overflow: TextOverflow.ellipsis,
                          maxLines: 1,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: _totalSearchSecondsElapsed > 75
                              ? AppColors.crimsonLight
                              : const Color(0xFFF1F5F9),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${(maxTotalDispatchTimeoutSeconds - _totalSearchSecondsElapsed).clamp(0, maxTotalDispatchTimeoutSeconds)}s left',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: _totalSearchSecondsElapsed > 75
                                ? AppColors.caliperCrimson
                                : AppColors.slateMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      width: 220,
                      height: 5,
                      child: LinearProgressIndicator(
                        value: (_totalSearchSecondsElapsed / maxTotalDispatchTimeoutSeconds).clamp(0.0, 1.0),
                        backgroundColor: const Color(0xFFF1F5F9),
                        valueColor: AlwaysStoppedAnimation<Color>(
                          _totalSearchSecondsElapsed > 75
                              ? AppColors.caliperCrimson
                              : AppColors.emeraldDark,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            if (!isOffered) ...[
              // Concentric Radar Canvas (5 km, 10 km, 15 km)
              DispatchRadarCanvas(
                sonarAnimation: _sonarController,
                searchRadiusKm: _searchRadiusKm,
              ),
              const SizedBox(height: 24),
              const Text(
                'Broadcasting Breakdown Beacon',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Querying verified mobile workshops within ${_searchRadiusKm.toStringAsFixed(1)} km of $_formattedSearchLocation...',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.slateMuted, fontSize: 12),
              ),
              const SizedBox(height: 16),
              _buildVehicleBadge(),
            ] else ...[
              // Requirement 2: Candidate Offer Expiration Timer Badge & Progress Bar
              Container(
                margin: const EdgeInsets.only(bottom: 14),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: const Color(0xFFFECACA)),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.caliperCrimson.withAlpha(15),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.access_time_filled, size: 16, color: AppColors.caliperCrimson),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            '${_offerCountdown}s remaining • Expiring',
                            style: const TextStyle(
                              color: AppColors.caliperCrimson,
                              fontSize: 13,
                              fontWeight: FontWeight.w900,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: SizedBox(
                        width: 200,
                        height: 4,
                        child: LinearProgressIndicator(
                          value: (_offerCountdown / 45.0).clamp(0.0, 1.0),
                          backgroundColor: const Color(0xFFFEE2E2),
                          valueColor: const AlwaysStoppedAnimation<Color>(AppColors.caliperCrimson),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const Text(
                'Mechanic Found • Candidate Queue',
                style: TextStyle(
                  color: AppColors.chassisText,
                  fontSize: 18,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Awaiting response from ${_candidateWorkshopName ?? 'nearby workshop'} near $_formattedSearchLocation',
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.slateMuted, fontSize: 11.5),
              ),
              const SizedBox(height: 16),
              _buildVehicleBadge(),
            ],

            const SizedBox(height: 24),
            OutlinedButton.icon(
              onPressed: _cancelSearch,
              icon: const Icon(Icons.close, size: 16, color: AppColors.caliperCrimson),
              label: const Text('Cancel Search', style: TextStyle(color: AppColors.caliperCrimson)),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppColors.crimsonBorder),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVehicleBadge() {
    return Container(
      constraints: const BoxConstraints(maxWidth: 320),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.cardWhite,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.slateBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          VehicleIllustration(vehicleType: widget.vehicleType, size: 28),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              '${widget.vehicleType} • ${widget.licensePlate}',
              style: const TextStyle(
                color: AppColors.chassisText,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssignedView() {
    final workshopName = _assignedMechanic?['workshop_name'] ?? 'Assigned Workshop';
    final fullName = _assignedMechanic?['full_name'] ?? 'Roadside Specialist';
    final phone = _assignedMechanic?['phone'] ?? '+880 1700-000000';
    final rating = (_assignedMechanic?['rating'] as num?)?.toDouble() ?? 5.0;
    final totalRescues = _assignedMechanic?['total_rescues'] ?? 0;
    final workshopAddress = _assignedMechanic?['workshop_address'] ?? 'Dhaka';

    double? distanceKm;
    if (_mechanicLat != null && _mechanicLng != null) {
      distanceKm = GeometryUtils.calculateDistanceKm(
        _mechanicLat!,
        _mechanicLng!,
        _resolvedBreakdownLat,
        _resolvedBreakdownLng,
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 12.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Assigned Technician Card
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
                  children: [
                    CircleAvatar(
                      radius: 26,
                      backgroundColor: const Color(0xFF1E293B),
                      child: Text(
                        fullName.length >= 2 ? fullName.substring(0, 2).toUpperCase() : 'RC',
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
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
                                  fullName,
                                  style: const TextStyle(
                                    color: AppColors.chassisText,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                  ),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.verified, color: AppColors.emeraldGps, size: 14),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            workshopName,
                            style: const TextStyle(
                              color: AppColors.caliperCrimson,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '$workshopAddress • ${rating.toStringAsFixed(1)} ★ ($totalRescues rescues)',
                            style: const TextStyle(color: AppColors.slateMuted, fontSize: 10.5),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(color: AppColors.slateBorder, height: 24),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () async {
                          final targetPhone = phone.isNotEmpty
                              ? phone
                              : (_assignedMechanic?['phone'] as String? ?? '');
                          if (targetPhone.isNotEmpty) {
                            final ok = await PhoneUtils.launchCall(targetPhone);
                            if (!ok && mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text('Could not open phone dialer for $workshopName ($targetPhone).'),
                                  backgroundColor: AppColors.caliperCrimson,
                                ),
                              );
                            }
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Mechanic phone number is unavailable.'),
                                backgroundColor: AppColors.caliperCrimson,
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.phone, size: 16, color: Colors.white),
                        label: const Text('Call Mechanic', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.emeraldGps,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Live Telemetry & Tracking Map Viewport
          Container(
            height: 240,
            decoration: BoxDecoration(
              color: AppColors.cardWhite,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.slateBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                RoadixMapView(
                  initialCenter: RoadixGeoPoint(
                    _resolvedBreakdownLat,
                    _resolvedBreakdownLng,
                  ),
                  initialZoom: 14.0,
                  breakdownPoint: RoadixGeoPoint(
                    _resolvedBreakdownLat,
                    _resolvedBreakdownLng,
                  ),
                  mechanicPoint: (_mechanicLat != null && _mechanicLng != null)
                      ? RoadixGeoPoint(_mechanicLat!, _mechanicLng!)
                      : null,
                  routePoints: _routeGeometry,
                  onMapCreated: (ctrl) {
                    _assignedMapController = ctrl;
                    _syncMapVisuals();
                  },
                ),
                // Dynamic Telemetry & ETA HUD
                Positioned(
                  top: 10,
                  left: 10,
                  right: 10,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: AppColors.cardWhite.withAlpha(240),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppColors.slateBorder),
                    ),
                    child: Row(
                      children: [
                        const CircleAvatar(
                          radius: 4,
                          backgroundColor: AppColors.emeraldDark,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            (_routeDistanceKm ?? distanceKm) != null
                                ? 'ETA: ~${_routeDurationMins ?? GeometryUtils.calculateEtaMinutes((_routeDistanceKm ?? distanceKm)!)} min • ${(_routeDistanceKm ?? distanceKm)!.toStringAsFixed(1)} km road'
                                : 'Awaiting technician GPS signal...',
                            style: const TextStyle(
                              color: AppColors.chassisText,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (_mechanicLat != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.emeraldLight,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Live GPS',
                              style: TextStyle(
                                color: AppColors.emeraldDark,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                // Recenter Camera Button (48x48dp accessible hit target)
                Positioned(
                  bottom: 10,
                  right: 10,
                  child: Semantics(
                    button: true,
                    label: 'Recenter tracking map',
                    child: Tooltip(
                      message: 'Recenter tracking map',
                      child: Material(
                        color: AppColors.cardWhite,
                        elevation: 2,
                        borderRadius: BorderRadius.circular(12),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(12),
                          onTap: () {
                            if (_assignedMapController != null) {
                              if (_mechanicLat != null && _mechanicLng != null) {
                                _assignedMapController!.animateCamera(
                                  RoadixGeoPoint(_mechanicLat!, _mechanicLng!),
                                );
                              } else {
                                _assignedMapController!.animateCamera(
                                  RoadixGeoPoint(
                                    widget.breakdownLat,
                                    widget.breakdownLng,
                                  ),
                                );
                              }
                            }
                          },
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppColors.slateBorder),
                            ),
                            child: const Icon(
                              Icons.my_location,
                              color: AppColors.chassisText,
                              size: 20,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Live Mission Status Indicator
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: _currentServiceStatus == 'completed'
                  ? AppColors.emeraldGps.withAlpha(20)
                  : (_currentServiceStatus == 'quote_pending'
                      ? AppColors.caliperCrimson.withAlpha(20)
                      : const Color(0xFFF1F5F9)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _currentServiceStatus == 'completed'
                    ? AppColors.emeraldGps
                    : (_currentServiceStatus == 'quote_pending'
                        ? AppColors.caliperCrimson
                        : AppColors.slateBorder),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  _currentServiceStatus == 'completed'
                      ? Icons.check_circle
                      : (_currentServiceStatus == 'quote_pending'
                          ? Icons.pending_actions
                          : Icons.autorenew),
                  color: _currentServiceStatus == 'completed'
                      ? AppColors.emeraldGps
                      : (_currentServiceStatus == 'quote_pending'
                          ? AppColors.caliperCrimson
                          : AppColors.slateMuted),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'STATUS: ${_currentServiceStatus.toUpperCase()}',
                        style: TextStyle(
                          color: _currentServiceStatus == 'completed'
                              ? AppColors.emeraldGps
                              : (_currentServiceStatus == 'quote_pending'
                                  ? AppColors.caliperCrimson
                                  : AppColors.chassisText),
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                      Text(
                        _getStatusDescription(_currentServiceStatus),
                        style: const TextStyle(
                          color: AppColors.chassisText,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Contextual Action Banners
          if (_currentServiceStatus == 'quote_pending' && _activeQuotation != null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFFFEF2F2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.caliperCrimson),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Technician has submitted a repair quotation.',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Review line items and approve before technician begins work.',
                    style: TextStyle(color: AppColors.slateMuted, fontSize: 11),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 40,
                    child: ElevatedButton(
                      onPressed: _showQuotationReviewSheet,
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.caliperCrimson),
                      child: const Text('REVIEW & APPROVE QUOTE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11)),
                    ),
                  ),
                ],
              ),
            ),
          ],

          if ((_currentServiceStatus == 'servicing' ||
                  _currentServiceStatus == 'completed') &&
              !_paymentDone &&
              _activeQuotation == null) ...[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.emeraldLight,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.emeraldDark),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _currentServiceStatus == 'completed'
                        ? 'Rescue Complete • Settle Invoice'
                        : 'Quotation Approved • Ready to Settle',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13.5,
                      color: AppColors.emeraldDark,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Review itemized digital invoice and complete settlement via SSLCommerz or cash.',
                    style: TextStyle(color: AppColors.slateMuted, fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: ElevatedButton(
                      onPressed: _showDigitalInvoiceAndPaymentSheet,
                      style: ElevatedButton.styleFrom(backgroundColor: AppColors.emeraldDark),
                      child: const Text('VIEW INVOICE & SETTLE (SSLCOMMERZ)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 20),
          const Text(
            'Assigned Breakdown Service',
            style: TextStyle(color: AppColors.chassisText, fontSize: 15, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            _getStatusDescription(_currentServiceStatus),
            style: const TextStyle(color: AppColors.slateMuted, fontSize: 11),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.cardWhite,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.slateBorder),
            ),
            child: Column(
              children: [
                _buildInfoRow('Request Code', _requestCode ?? 'RDX-PENDING'),
                const SizedBox(height: 8),
                _buildInfoRow('Fault Category', widget.selectedFault),
                const SizedBox(height: 8),
                _buildInfoRow('Vehicle', '${widget.vehicleType} (${widget.licensePlate})'),
                const SizedBox(height: 8),
                _buildInfoRow('Location', _resolvedBreakdownAddress),
              ],
            ),
          ),
          if (_currentServiceStatus == 'assigned') ...[
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _cancelSearch,
                icon: const Icon(
                  Icons.cancel_outlined,
                  size: 16,
                  color: AppColors.caliperCrimson,
                ),
                label: const Text(
                  'Cancel Assignment',
                  style: TextStyle(
                    color: AppColors.caliperCrimson,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.crimsonBorder),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text('Return to Home Dashboard', style: TextStyle(color: AppColors.slateMuted)),
            ),
          ),
        ],
      ),
    );
  }

  String _getStatusDescription(String status) {
    switch (status) {
      case 'assigned':
        return 'Technician has accepted your offer and is preparing to mobilize.';
      case 'en_route':
        return 'Technician is en route to your breakdown position.';
      case 'arrived':
        return 'Technician has arrived at the breakdown scene.';
      case 'diagnosing':
        return 'Technician is conducting diagnostic inspection of vehicle.';
      case 'quote_pending':
        return 'Technician has prepared a quotation requiring your approval.';
      case 'servicing':
        return 'Repair work is currently underway on your vehicle.';
      case 'completed':
        return 'Breakdown rescue completed successfully!';
      default:
        return 'Active roadside assistance operation.';
    }
  }

  Widget _buildExhaustedView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: const BoxDecoration(
                color: Color(0xFFFEF2F2),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.location_off, color: AppColors.caliperCrimson, size: 32),
            ),
            const SizedBox(height: 20),
            const Text(
              'No Mechanics in 15 km Radius',
              style: TextStyle(color: AppColors.chassisText, fontSize: 18, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 8),
            Text(
              'We expanded the search to the maximum 15.0 km radius around $_formattedSearchLocation, but no verified on-duty mechanics are currently available.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.slateMuted, fontSize: 12),
            ),
            if (_isLoadingFallbackWorkshops) ...[
              const SizedBox(height: 16),
              const CircularProgressIndicator(strokeWidth: 2),
            ] else if (_fallbackWorkshops.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.cardWhite,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.slateBorder),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Nearby Roadside Workshops',
                      style: TextStyle(
                        color: AppColors.chassisText,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    for (final w in _fallbackWorkshops) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(
                          children: [
                            Icon(
                              w['verified'] == true
                                  ? Icons.verified_outlined
                                  : Icons.build_circle_outlined,
                              size: 16,
                              color: w['verified'] == true
                                  ? AppColors.emeraldDark
                                  : AppColors.slateMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    w['name']?.toString() ?? 'Workshop',
                                    style: const TextStyle(
                                      color: AppColors.chassisText,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    w['address']?.toString() ?? 'Dhaka',
                                    style: const TextStyle(
                                      color: AppColors.slateMuted,
                                      fontSize: 10.5,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                            if (w['distance_km'] != null)
                              Text(
                                '${(w['distance_km'] as num).toStringAsFixed(1)} km',
                                style: const TextStyle(
                                  color: AppColors.chassisText,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: () async {
                  final ok = await PhoneUtils.launchCall('999');
                  if (!ok && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Could not open 999 dialer. Please dial 999 manually.'),
                        backgroundColor: AppColors.caliperCrimson,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.emergency, color: Colors.white),
                label: const Text('CALL EMERGENCY HELPLINE (999)', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.caliperCrimson,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                onPressed: _cancelAndStartFresh,
                icon: const Icon(Icons.refresh, size: 16, color: AppColors.chassisText),
                label: const Text(
                  'RETRY SEARCH (NEW REQUEST)',
                  style: TextStyle(
                    color: AppColors.chassisText,
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.slateBorder),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
              child: const Text('Return to Home Dashboard', style: TextStyle(color: AppColors.slateMuted)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildErrorView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, color: AppColors.caliperCrimson, size: 48),
            const SizedBox(height: 16),
            const Text(
              'Dispatch Request Error',
              style: TextStyle(color: AppColors.chassisText, fontSize: 18, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Text(
              _errorMessage ?? 'Unable to communicate with the dispatch engine. Please check network connection.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppColors.slateMuted, fontSize: 12),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: _requestId != null ? _resumeExistingRequest : _createAndDispatch,
              style: ElevatedButton.styleFrom(backgroundColor: AppColors.caliperCrimson),
              child: const Text('Retry Search', style: TextStyle(color: Colors.white)),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Go Back', style: TextStyle(color: AppColors.slateMuted)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCancelledView() {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                color: AppColors.caliperCrimson.withAlpha(20),
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.caliperCrimson.withAlpha(60),
                  width: 2,
                ),
              ),
              child: const Icon(
                Icons.cancel_outlined,
                color: AppColors.caliperCrimson,
                size: 42,
              ),
            ),
            const SizedBox(height: 20),
            const Text(
              'Emergency Request Cancelled',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.chassisText,
                fontSize: 20,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            if (_requestCode != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.porcelainBg,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: AppColors.slateBorder),
                ),
                child: Text(
                  'Code: $_requestCode',
                  style: const TextStyle(
                    color: AppColors.slateMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            const Text(
              'Your roadside assistance dispatch request has been safely cancelled. No workshops or technicians are dispatched to your coordinates.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.slateMuted,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 28),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton.icon(
                onPressed: _cancelAndStartFresh,
                icon: const Icon(Icons.refresh, color: Colors.white, size: 18),
                label: const Text(
                  'START NEW EMERGENCY REQUEST',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 12,
                    letterSpacing: 0.5,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.caliperCrimson,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  elevation: 0,
                ),
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 44,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
                icon: const Icon(Icons.home_outlined, size: 18, color: AppColors.chassisText),
                label: const Text(
                  'RETURN TO HOME DASHBOARD',
                  style: TextStyle(
                    color: AppColors.chassisText,
                    fontWeight: FontWeight.w700,
                    fontSize: 11.5,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: const BorderSide(color: AppColors.slateBorder),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                  backgroundColor: AppColors.cardWhite,
                ),
              ),
            ),
            const SizedBox(height: 20),
            TextButton.icon(
              onPressed: () => PhoneUtils.launchCall('999'),
              icon: const Icon(Icons.phone_in_talk, size: 14, color: AppColors.caliperCrimson),
              label: const Text(
                'Need immediate police/fire assistance? Call 999',
                style: TextStyle(
                  color: AppColors.caliperCrimson,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInfoRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: AppColors.slateMuted, fontSize: 11.5),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            style: const TextStyle(color: AppColors.chassisText, fontSize: 12, fontWeight: FontWeight.w700),
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
            maxLines: 2,
          ),
        ),
      ],
    );
  }
}
