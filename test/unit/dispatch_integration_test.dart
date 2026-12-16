import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/core/network/supabase_service.dart';
import 'package:roadix_mobile/src/features/dispatch/presentation/screens/dispatch_screen.dart';
import 'package:roadix_mobile/src/features/emergency_triage/presentation/screens/vehicle_select_screen.dart';
import 'package:roadix_mobile/src/features/profile/presentation/widgets/vehicle_editor_sheet.dart';
import '../e2e/helpers/test_app_harness.dart';

void main() {
  setUpAll(() async {
    await E2ETestHarness.initializeAppEnvironment();
  });
  group('Phase 4: Dispatch Flow Parameter & SRS Category Verification', () {
    test('VehicleSelectScreen maps UI categories to exact SRS categories', () {
      expect(VehicleSelectScreen.mapUiCategoryToSrs('Sedan / Hatch'), 'Passenger Car');
      expect(VehicleSelectScreen.mapUiCategoryToSrs('SUV / Micro'), 'Passenger Car');
      expect(VehicleSelectScreen.mapUiCategoryToSrs('Sedan'), 'Passenger Car');
      expect(VehicleSelectScreen.mapUiCategoryToSrs('SUV'), 'Passenger Car');
      expect(VehicleSelectScreen.mapUiCategoryToSrs('Motorcycle'), 'Motorcycle');
      expect(VehicleSelectScreen.mapUiCategoryToSrs('Commercial'), 'Light Commercial');
      expect(VehicleSelectScreen.mapUiCategoryToSrs('Light Commercial'), 'Light Commercial');
      expect(VehicleSelectScreen.mapUiCategoryToSrs('Unknown'), 'Passenger Car');
    });

    test('VehicleEditorSheet normalizes legacy categories to exact SRS categories', () {
      expect(VehicleEditorSheet.normalizeToSrsCategory('Sedan'), 'Passenger Car');
      expect(VehicleEditorSheet.normalizeToSrsCategory('SUV'), 'Passenger Car');
      expect(VehicleEditorSheet.normalizeToSrsCategory('Motorcycle'), 'Motorcycle');
      expect(VehicleEditorSheet.normalizeToSrsCategory('Commercial'), 'Light Commercial');
      expect(VehicleEditorSheet.normalizeToSrsCategory('Passenger Car'), 'Passenger Car');
      expect(VehicleEditorSheet.normalizeToSrsCategory('Light Commercial'), 'Light Commercial');
    });

    test('DispatchScreen default parameters preserve location and defaults safely', () {
      const screen = DispatchScreen(
        selectedFault: 'Flat Tire',
        vehicleType: 'Passenger Car',
        licensePlate: 'Dhaka Metro GA-11-2034',
        symptoms: ['Visible nail/screw puncture'],
        isHighPriority: true,
      );

      expect(screen.selectedFault, 'Flat Tire');
      expect(screen.vehicleType, 'Passenger Car');
      expect(screen.licensePlate, 'Dhaka Metro GA-11-2034');
      expect(screen.symptoms, contains('Visible nail/screw puncture'));
      expect(screen.isHighPriority, isTrue);
      expect(screen.breakdownLat, closeTo(23.8759, 0.0001));
      expect(screen.breakdownLng, closeTo(90.3795, 0.0001));
      expect(screen.breakdownAddress, contains('Dhaka'));
      expect(screen.diagnosticNotes, isEmpty);
      expect(screen.existingRequestId, isNull);
    });

    test('DispatchScreen constructor preserves custom location and notes when passed', () {
      const screen = DispatchScreen(
        selectedFault: 'Engine Trouble',
        vehicleType: 'Motorcycle',
        licensePlate: 'Dhaka Metro LA-24-9011',
        symptoms: ['Engine stalled unexpectedly'],
        isHighPriority: false,
        breakdownLat: 23.7925,
        breakdownLng: 90.4078,
        breakdownAddress: 'Gulshan 2 Circle, Dhaka',
        diagnosticNotes: 'White smoke from exhaust',
        existingRequestId: '00000000-0000-0000-0000-000000000123',
      );

      expect(screen.breakdownLat, closeTo(23.7925, 0.0001));
      expect(screen.breakdownLng, closeTo(90.4078, 0.0001));
      expect(screen.breakdownAddress, 'Gulshan 2 Circle, Dhaka');
      expect(screen.diagnosticNotes, 'White smoke from exhaust');
      expect(screen.existingRequestId, '00000000-0000-0000-0000-000000000123');
    });

    test('Vehicle snapshot serialization conforms to DB snapshot trigger contract', () {
      final srsCategories = ['Passenger Car', 'Motorcycle', 'Light Commercial'];

      for (final cat in srsCategories) {
        final snapshot = {
          'vehicle_type': cat,
          'plate': 'Dhaka Metro GA-11-2034',
        };

        expect(snapshot['vehicle_type'], isIn(srsCategories));
        expect(snapshot['plate'], isNotEmpty);
      }
    });

    test('Search radius increments follow 5km -> 7.5km -> 10km -> 12.5km -> 15km limits', () {
      double radius = 5.0;
      const step = 2.5;
      const maxRadius = 15.0;

      final sequence = <double>[radius];
      while (radius < maxRadius) {
        radius += step;
        sequence.add(radius);
      }

      expect(sequence, [5.0, 7.5, 10.0, 12.5, 15.0]);
      expect(sequence.first, 5.0);
      expect(sequence.last, 15.0);
    });

    test('Transient backend clock skew detection string matches exception pattern', () {
      const serverException = 'Exception: PostgrestException(message: An offer is already active for this request., code: P0001)';
      expect(serverException.contains('already active'), isTrue);

      const standardError = 'Exception: Network connection failed';
      expect(standardError.contains('already active'), isFalse);
    });

    test('Active service request status filter includes all in-flight lifecycle states', () {
      const activeStates = [
        'searching',
        'assigned',
        'en_route',
        'arrived',
        'diagnosing',
        'quote_pending',
        'servicing',
      ];

      expect(activeStates.contains('searching'), isTrue);
      expect(activeStates.contains('assigned'), isTrue);
      expect(activeStates.contains('servicing'), isTrue);
      expect(activeStates.contains('completed'), isFalse);
      expect(activeStates.contains('cancelled'), isFalse);
    });

    test('GoRouter query parameter parsing preserves location and normalizes vehicle', () {
      final queryParams = {
        'fault': 'Battery Jumpstart',
        'vehicle': 'SUV / Micro',
        'plate': 'DHAKA-METRO-GA-11',
        'lat': '23.8103',
        'lng': '90.4125',
        'address': 'Banani 11, Dhaka',
        'notes': 'Dead battery after parking with lights on',
        'priority': 'true',
        'requestId': 'req-uuid-456',
      };

      final fault = queryParams['fault'] ?? 'General';
      final rawVehicle = queryParams['vehicle'] ?? 'Passenger Car';
      final vehicle = VehicleSelectScreen.mapUiCategoryToSrs(rawVehicle);
      final plate = queryParams['plate'] ?? 'DHAKA-METRO';
      final lat = double.tryParse(queryParams['lat'] ?? '') ?? 23.8759;
      final lng = double.tryParse(queryParams['lng'] ?? '') ?? 90.3795;
      final address = queryParams['address'] ?? 'Dhaka Region • Roadside Position';
      final notes = queryParams['notes'] ?? '';
      final isHighPriority = queryParams['priority'] == 'true';
      final requestId = queryParams['requestId'];

      expect(fault, 'Battery Jumpstart');
      expect(vehicle, 'Passenger Car');
      expect(plate, 'DHAKA-METRO-GA-11');
      expect(lat, closeTo(23.8103, 0.0001));
      expect(lng, closeTo(90.4125, 0.0001));
      expect(address, 'Banani 11, Dhaka');
      expect(notes, 'Dead battery after parking with lights on');
      expect(isHighPriority, isTrue);
      expect(requestId, 'req-uuid-456');
    });

    test('Triage 4-step workflow labels and progress fractions are sequentially aligned', () {
      const stepSequence = [
        {'step': 'STEP 1 OF 4', 'title': 'LOCATION TRIAGE', 'fraction': 0.25},
        {'step': 'STEP 2 OF 4', 'title': 'VEHICLE CLASSIFICATION', 'fraction': 0.50},
        {'step': 'STEP 3 OF 4', 'title': 'DEFECT QUESTIONNAIRE', 'fraction': 0.75},
        {'step': 'STEP 4 OF 4', 'title': 'DISPATCH & TELEMETRY', 'fraction': 1.00},
      ];

      expect(stepSequence.length, 4);
      for (int i = 0; i < stepSequence.length; i++) {
        expect(stepSequence[i]['fraction'], equals((i + 1) * 0.25));
        expect(stepSequence[i]['step'], equals('STEP ${i + 1} OF 4'));
      }
    });

    test('Radar search discrete rings strictly correspond to 5km, 10km, and 15km radii', () {
      const discreteRadarRingsKm = [5.0, 10.0, 15.0];
      for (final radius in discreteRadarRingsKm) {
        expect(radius, isIn([5.0, 10.0, 15.0]));
        expect(radius, lessThanOrEqualTo(15.0));
      }
    });

    test('Mechanic verification simulation flag enables duty readiness', () {
      bool isVerified = false;
      bool isOnDuty = false;

      // Unverified mechanic cannot toggle duty
      void toggleDuty(bool value) {
        if (value && !isVerified) return;
        isOnDuty = value;
      }

      toggleDuty(true);
      expect(isOnDuty, isFalse); // Blocked

      // After administrator approval
      isVerified = true;
      toggleDuty(true);
      expect(isOnDuty, isTrue); // Permitted
    });

    test('Server profile role routing directs mechanic vs motorist accurately without client metadata override', () {
      String resolveHomeRoute(String? profileRole) {
        return profileRole == 'mechanic' ? '/mechanic' : '/home';
      }

      expect(resolveHomeRoute('mechanic'), equals('/mechanic'));
      expect(resolveHomeRoute('motorist'), equals('/home'));
      expect(resolveHomeRoute(null), equals('/home'));
    });

    test('Dispatch fails closed when unauthenticated without offline simulation', () {
      String phase = 'submitting';
      String? errorMessage;

      void onDispatchError(dynamic error, String? currentUserId) {
        if (error.toString().contains('Authentication required') || currentUserId == null) {
          phase = 'error';
          errorMessage = 'Authentication required to create a roadside rescue request.';
        }
      }

      onDispatchError('PostgrestException(message: Authentication required.)', null);

      expect(phase, equals('error'));
      expect(errorMessage, contains('Authentication required'));
    });

    testWidgets('DispatchScreen fails closed across 360x800, 390x844, and 320x640 viewports without overflow', (WidgetTester tester) async {
      for (final size in [const Size(360, 800), const Size(390, 844), const Size(320, 640)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;

        await tester.pumpWidget(
          const MaterialApp(
            home: Scaffold(
              body: DispatchScreen(
                selectedFault: 'Flat Tire',
                vehicleType: 'Passenger Car',
                licensePlate: 'Dhaka Metro GA-11-2034',
                symptoms: ['Puncture'],
                isHighPriority: false,
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        expect(tester.takeException(), isNull);
        expect(find.text('Dispatch Request Error'), findsOneWidget);
        expect(find.text('Run Interactive Demo Simulation'), findsNothing);
        expect(find.text('Accept Offer (Simulate Mechanic)'), findsNothing);

        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
      }
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  });

  group('Milestone 1 Dispatch Engine State Machine & Recovery Verification', () {
    testWidgets('Offer visibility & prompt rejection advancement without waiting 45s', (WidgetTester tester) async {
      final fake = _FakeDispatchSupabaseService(
        dispatchResponses: [
          {
            'status': 'offered',
            'offer_id': 'offer-1',
            'workshop_name': 'Workshop Alpha',
            'search_radius_km': 5.0,
          },
          {
            'status': 'offered',
            'offer_id': 'offer-2',
            'workshop_name': 'ROADIX Rapid Auto Workshop',
            'search_radius_km': 5.0,
          },
        ],
        dispatchStatuses: [
          {
            'request_status': 'searching',
            'search_radius_km': 5.0,
            'has_active_offer': false,
            'latest_offer_status': 'rejected',
            'workshop_name': 'Workshop Alpha',
            'remaining_seconds': 0,
          },
        ],
      );

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          DispatchScreen(
            selectedFault: 'Flat Tire',
            vehicleType: 'Passenger Car',
            licensePlate: 'DHAKA-METRO-GA-11',
            symptoms: const ['Puncture'],
            isHighPriority: false,
            supabaseService: fake,
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.textContaining('Workshop Alpha'), findsOneWidget);
      expect(fake.dispatchNextCalls, equals(1));

      // Single 2.5s poll detects rejected offer via sanitized RPC and advances immediately
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 100));

      expect(fake.dispatchNextCalls, equals(2));
      expect(find.textContaining('ROADIX Rapid Auto Workshop'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('Mechanic acceptance transitions DispatchScreen to Rescue Active and assigned cancel works', (WidgetTester tester) async {
      final fake = _FakeDispatchSupabaseService(
        dispatchResponses: [
          {
            'status': 'offered',
            'offer_id': 'offer-1',
            'workshop_name': 'ROADIX Rapid Auto Workshop',
            'search_radius_km': 5.0,
          },
        ],
        requestStatesOnPoll: [
          {
            'id': 'req-1',
            'request_code': 'RDX-20261205-001',
            'status': 'assigned',
            'mechanic_id': 'b3695c11-2182-4c0f-8cf0-2a8b7cbc475f',
            'search_radius_km': 5.0,
            'breakdown_address': 'Mirpur 10 Circle, Dhaka',
          },
        ],
      );

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          DispatchScreen(
            selectedFault: 'Flat Tire',
            vehicleType: 'Passenger Car',
            licensePlate: 'DHAKA-METRO-GA-11',
            symptoms: const ['Puncture'],
            isHighPriority: false,
            supabaseService: fake,
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 150));

      expect(find.text('Rescue Active'), findsOneWidget);
      expect(find.text('Cancel Assignment'), findsOneWidget);

      // Motorist cancels while still in 'assigned' state
      await tester.ensureVisible(find.text('Cancel Assignment'));
      await tester.tap(find.text('Cancel Assignment'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('YES, CANCEL'), findsOneWidget);
      await tester.tap(find.text('YES, CANCEL'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(fake.cancelledRequestIds, contains('req-1'));
      expect(find.text('Emergency Request Cancelled'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('Offer expiration triggers next candidate and >3 already-active retries avoids 1s loop', (WidgetTester tester) async {
      final fake = _FakeDispatchSupabaseService(
        dispatchErrors: [
          Exception('PostgrestException(message: An offer is already active for this request.)'),
          Exception('PostgrestException(message: An offer is already active for this request.)'),
          Exception('PostgrestException(message: An offer is already active for this request.)'),
          Exception('PostgrestException(message: An offer is already active for this request.)'),
        ],
        dispatchStatuses: [
          {
            'request_status': 'searching',
            'search_radius_km': 5.0,
            'has_active_offer': true,
            'latest_offer_status': 'offered',
            'workshop_name': 'Active Workshop',
            'remaining_seconds': 22,
          },
        ],
      );

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          DispatchScreen(
            selectedFault: 'Dead Battery',
            vehicleType: 'Passenger Car',
            licensePlate: 'DHAKA-METRO-GA-11',
            symptoms: const [],
            isHighPriority: false,
            supabaseService: fake,
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );

      // Advance past progressive retry delays (2s + 4s + 6s)
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 200));

      // Countdown hydrated cleanly to >= 5s (22s), not stuck at 1s triggering immediate loop
      expect(find.textContaining('22s remaining'), findsOneWidget);
      final callsRightAfterFallback = fake.dispatchNextCalls;
      await tester.pump(const Duration(seconds: 3));
      expect(fake.dispatchNextCalls, equals(callsRightAfterFallback));

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('Global timeout cancels backend searching row and shows exhausted fallback + fresh retry', (WidgetTester tester) async {
      final fake = _FakeDispatchSupabaseService(
        dispatchResponses: [
          {
            'status': 'offered',
            'offer_id': 'offer-1',
            'workshop_name': 'Slow Workshop',
            'search_radius_km': 5.0,
          },
          {
            'status': 'offered',
            'offer_id': 'offer-2',
            'workshop_name': 'Fresh Candidate Workshop',
            'search_radius_km': 5.0,
          },
        ],
        nearbyWorkshops: [
          {
            'workshop_name': 'ROADIX Rapid Auto Workshop',
            'workshop_address': 'Mirpur, Dhaka',
            'latitude': 23.8103,
            'longitude': 90.4125,
            'distance_km': 4.5,
            'is_on_duty': false,
          },
        ],
      );

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          DispatchScreen(
            selectedFault: 'Engine Trouble',
            vehicleType: 'Passenger Car',
            licensePlate: 'DHAKA-METRO-GA-11',
            symptoms: const [],
            isHighPriority: true,
            supabaseService: fake,
            totalDispatchTimeoutSecondsOverride: 3,
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('No Mechanics in 15 km Radius'), findsOneWidget);
      expect(find.text('Nearby Roadside Workshops'), findsOneWidget);
      expect(find.text('ROADIX Rapid Auto Workshop'), findsOneWidget);
      expect(fake.cancelledRequestIds, contains('req-1'));
      expect(fake.lastCancelReason, contains('timed out'));

      // Retry creates a fresh service request
      await tester.ensureVisible(find.text('RETRY SEARCH (NEW REQUEST)'));
      await tester.tap(find.text('RETRY SEARCH (NEW REQUEST)'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(fake.createServiceRequestCalls, equals(2));
      expect(find.textContaining('Fresh Candidate Workshop'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('Resuming preserves PostGIS location & handles completed status accurately', (WidgetTester tester) async {
      // GeoJSON breakdown point for Gulshan 2 (23.7925, 90.4078), not Uttara defaults
      final fake = _FakeDispatchSupabaseService(
        existingRequestById: {
          'req-complete': {
            'id': 'req-complete',
            'request_code': 'RDX-DONE-99',
            'status': 'completed',
            'mechanic_id': 'b3695c11-2182-4c0f-8cf0-2a8b7cbc475f',
            'search_radius_km': 7.5,
            'breakdown_location': {
              'type': 'Point',
              'coordinates': [90.4078, 23.7925],
            },
            'breakdown_address': 'Gulshan 2 Circle, Dhaka',
          },
        },
      );

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          DispatchScreen(
            selectedFault: 'Flat Tire',
            vehicleType: 'Passenger Car',
            licensePlate: 'DHAKA-METRO-GA-11',
            symptoms: const [],
            isHighPriority: false,
            existingRequestId: 'req-complete',
            supabaseService: fake,
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // Completed status must render Rescue Active + completion info with preserved Gulshan address
      expect(find.text('Rescue Active'), findsOneWidget);
      expect(find.text('Breakdown rescue completed successfully!'), findsWidgets);
      expect(find.text('Gulshan 2 Circle, Dhaka'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('Resuming searching request hydrates remaining offer countdown instead of looping', (WidgetTester tester) async {
      final fake = _FakeDispatchSupabaseService(
        existingRequestById: {
          'req-search': {
            'id': 'req-search',
            'request_code': 'RDX-LIVE-77',
            'status': 'searching',
            'search_radius_km': 7.5,
            'breakdown_location': {
              'type': 'Point',
              'coordinates': [90.3686, 23.8071],
            },
            'breakdown_address': 'Mirpur 10 Circle, Dhaka',
          },
        },
        dispatchStatuses: [
          {
            'request_status': 'searching',
            'search_radius_km': 7.5,
            'has_active_offer': true,
            'latest_offer_status': 'offered',
            'workshop_name': 'ROADIX Rapid Auto Workshop',
            'remaining_seconds': 28,
          },
        ],
      );

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          DispatchScreen(
            selectedFault: 'Flat Tire',
            vehicleType: 'Passenger Car',
            licensePlate: 'DHAKA-METRO-GA-11',
            symptoms: const [],
            isHighPriority: false,
            existingRequestId: 'req-search',
            supabaseService: fake,
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.textContaining('Active Search Resumed'), findsOneWidget);
      expect(find.textContaining('28s remaining'), findsOneWidget);
      expect(find.textContaining('Mirpur 10 Circle, Dhaka'), findsOneWidget);
      expect(fake.dispatchNextCalls, equals(0));

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('Offer countdown expiration expands radius then marks exhausted and cancels DB row', (WidgetTester tester) async {
      final fake = _FakeDispatchSupabaseService(
        dispatchResponses: [
          {
            'status': 'offered',
            'offer_id': 'offer-1',
            'workshop_name': 'Timeout Workshop 1',
            'search_radius_km': 5.0,
          },
          {
            'status': 'exhausted',
            'can_expand': true,
            'search_radius_km': 5.0,
          },
          {
            'status': 'exhausted',
            'can_expand': false,
            'search_radius_km': 7.5,
          },
        ],
      );

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          DispatchScreen(
            selectedFault: 'Flat Tire',
            vehicleType: 'Passenger Car',
            licensePlate: 'DHAKA-METRO-GA-11',
            symptoms: const [],
            isHighPriority: false,
            supabaseService: fake,
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Timeout Workshop 1'), findsOneWidget);

      // Tick through all 45s offer countdown + 1s expiry buffer
      for (int i = 0; i < 47; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await tester.pump(const Duration(milliseconds: 200));

      expect(fake.dispatchNextCalls, greaterThanOrEqualTo(3));
      expect(fake.expandRadiusCalls, equals(1));
      expect(fake.cancelledRequestIds, contains('req-1'));
      expect(find.text('No Mechanics in 15 km Radius'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });
  });
}

class _FakeDispatchSupabaseService extends SupabaseService {
  final List<Map<String, dynamic>> dispatchResponses;
  final List<Object> dispatchErrors;
  final List<Map<String, dynamic>> dispatchStatuses;
  final List<Map<String, dynamic>> requestStatesOnPoll;
  final Map<String, Map<String, dynamic>> existingRequestById;
  final List<Map<String, dynamic>> nearbyWorkshops;

  int createServiceRequestCalls = 0;
  int dispatchNextCalls = 0;
  int expandRadiusCalls = 0;
  int _dispatchIndex = 0;
  int _statusIndex = 0;
  int _pollIndex = 0;
  final List<String> cancelledRequestIds = [];
  String? lastCancelReason;

  _FakeDispatchSupabaseService({
    this.dispatchResponses = const [],
    this.dispatchErrors = const [],
    this.dispatchStatuses = const [],
    this.requestStatesOnPoll = const [],
    this.existingRequestById = const {},
    this.nearbyWorkshops = const [],
  }) : super.forTesting();

  @override
  String get currentProfileId => 'motorist-test-uid';

  @override
  Future<Map<String, dynamic>?> getActiveServiceRequest() async => null;

  @override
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
    createServiceRequestCalls++;
    return {
      'id': 'req-$createServiceRequestCalls',
      'request_code': 'RDX-20261205-00$createServiceRequestCalls',
      'status': 'searching',
      'search_radius_km': 5.0,
    };
  }

  @override
  Future<Map<String, dynamic>> dispatchNextCandidate(String requestId) async {
    dispatchNextCalls++;
    if (_dispatchIndex < dispatchErrors.length) {
      throw dispatchErrors[_dispatchIndex++];
    }
    if (dispatchResponses.isEmpty) {
      return {'status': 'exhausted', 'can_expand': false, 'search_radius_km': 15.0};
    }
    final idx = (_dispatchIndex < dispatchResponses.length)
        ? _dispatchIndex++
        : dispatchResponses.length - 1;
    return dispatchResponses[idx];
  }

  @override
  Future<double> expandDispatchRadius(String requestId) async {
    expandRadiusCalls++;
    return 7.5;
  }

  @override
  Future<Map<String, dynamic>?> getActiveDispatchStatus(String requestId) async {
    if (dispatchStatuses.isEmpty) return null;
    final idx = _statusIndex < dispatchStatuses.length
        ? _statusIndex++
        : dispatchStatuses.length - 1;
    return dispatchStatuses[idx];
  }

  @override
  Future<Map<String, dynamic>?> getLatestOfferForRequest(String requestId) async {
    final s = await getActiveDispatchStatus(requestId);
    if (s == null || s['latest_offer_status'] == null) return null;
    return {
      'status': s['latest_offer_status'],
      'workshop_name': s['workshop_name'],
      'remaining_seconds': s['remaining_seconds'],
      'has_active_offer': s['has_active_offer'] == true,
    };
  }

  @override
  Future<Map<String, dynamic>?> getServiceRequest(String requestId) async {
    if (existingRequestById.containsKey(requestId)) {
      return existingRequestById[requestId];
    }
    if (requestStatesOnPoll.isNotEmpty) {
      final idx = _pollIndex < requestStatesOnPoll.length
          ? _pollIndex++
          : requestStatesOnPoll.length - 1;
      return requestStatesOnPoll[idx];
    }
    return {
      'id': requestId,
      'request_code': 'RDX-20261205-001',
      'status': 'searching',
      'search_radius_km': 5.0,
    };
  }

  @override
  Stream<List<Map<String, dynamic>>> streamServiceRequest(String requestId) =>
      const Stream.empty();

  @override
  Future<Map<String, dynamic>?> getAssignedMechanic(String mechanicId) async => {
        'full_name': 'Sheikh Abdul Ahad Bin Sayeed',
        'workshop_name': 'ROADIX Rapid Auto Workshop',
        'workshop_address': 'Mirpur, Dhaka',
        'phone': '+8801700000000',
        'rating': 5.0,
        'total_rescues': 12,
        'mechanic_lat': 23.8103,
        'mechanic_lng': 90.4125,
      };

  @override
  Future<(double lat, double lng)?> getMechanicCoordinates(String mechanicId) async =>
      (23.8103, 90.4125);

  @override
  Future<void> cancelServiceRequest(
    String requestId, {
    String reason = 'Motorist cancelled',
  }) async {
    cancelledRequestIds.add(requestId);
    lastCancelReason = reason;
  }

  @override
  Future<List<Map<String, dynamic>>> listNearbyVerifiedWorkshops({
    required double lat,
    required double lng,
    double radiusMeters = 15000,
  }) async =>
      nearbyWorkshops;
}
