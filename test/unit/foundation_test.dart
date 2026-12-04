import 'package:test/test.dart';
import 'package:roadix_mobile/src/app/config/app_config.dart';
import 'package:roadix_mobile/src/core/errors/error_formatter.dart'
    as app_errors;
import 'package:roadix_mobile/src/features/emergency_triage/application/triage_controller.dart';
import 'package:roadix_mobile/src/features/emergency_triage/domain/models/triage_state.dart';

void main() {
  group('AppConfig Unit Tests', () {
    test('default configuration provides valid backend and tile endpoints', () {
      expect(AppConfig.supabaseUrl, isNotEmpty);
      expect(AppConfig.supabaseAnonKey, isNotEmpty);
      expect(
        AppConfig.mapStyleUrl.contains('geoapify') ||
            AppConfig.mapStyleUrl.contains('openfreemap'),
        isTrue,
      );
      expect(AppConfig.initialSearchRadiusKm, equals(5.0));
      expect(AppConfig.expansionRadiusKm, equals(2.5));
      expect(AppConfig.dispatchTimeoutSeconds, equals(45));
      expect(AppConfig.emergencyHotline, equals('999'));
      expect(AppConfig.isConfigured, isTrue);
    });
  });

  group('ErrorFormatter Unit Tests', () {
    test('Formats Exceptions and StateErrors cleanly without internal prefixes', () {
      expect(
        app_errors.ErrorFormatter.format(Exception('Network timeout')),
        equals('Network timeout'),
      );
      expect(
        app_errors.ErrorFormatter.format(
            StateError('Authentication required to dispatch.')),
        equals('Authentication required to dispatch.'),
      );
    });

    test('Maps SocketException / HTTP connectivity errors to friendly message', () {
      final msg = app_errors.ErrorFormatter.format(
        Exception('SocketException: Failed host lookup'),
      );
      expect(msg.toLowerCase(), contains('network'));
    });
  });

  group('TriageController & TriageState Unit Tests', () {
    test('initial state has default coordinates and null fault', () {
      final controller = TriageController();
      expect(controller.state.selectedFault, isNull);
      expect(controller.state.latitude, equals(23.8759));
      expect(controller.state.longitude, equals(90.3795));
      expect(controller.state.isReadyForDispatch, isFalse);
    });

    test('multi-step triage preserves location, vehicle, and notes', () {
      final controller = TriageController();

      // Step 1: Select fault
      controller.selectFault('Flat Tire');
      expect(controller.state.selectedFault, equals('Flat Tire'));

      // Step 2: Set exact GPS coordinates & address
      controller.updateLocation(
        latitude: 23.7925,
        longitude: 90.4078,
        address: 'Gulshan 2, Dhaka',
      );
      expect(controller.state.latitude, equals(23.7925));
      expect(controller.state.longitude, equals(90.4078));
      expect(controller.state.pickupAddress, equals('Gulshan 2, Dhaka'));

      // Step 3: Select vehicle
      controller.selectVehicle(
        vehicleType: 'Car / Sedan',
        licensePlate: 'DHAKA-METRO-GA-11-2233',
      );
      expect(controller.state.vehicleType, equals('Car / Sedan'));
      expect(controller.state.licensePlate, equals('DHAKA-METRO-GA-11-2233'));

      // Step 4: Add diagnostic details
      controller.updateFaultDetails(
        symptoms: ['Punctured front-left tire'],
        notes: 'Near the traffic circle, vehicle on hazard lights',
        isInLiveLane: true,
        hazardsWorking: true,
        isHighPriority: true,
      );
      expect(controller.state.symptoms, contains('Punctured front-left tire'));
      expect(controller.state.notes, contains('traffic circle'));
      expect(controller.state.isInLiveLane, isTrue);
      expect(controller.state.isHighPriority, isTrue);
      expect(controller.state.isReadyForDispatch, isTrue);

      // Step 5: Assign active request id
      controller.setActiveRequestId('req-12345');
      expect(controller.state.activeRequestId, equals('req-12345'));

      // Reset
      controller.reset();
      expect(controller.state, equals(const TriageState()));
      expect(controller.state.isReadyForDispatch, isFalse);
    });
  });
}
