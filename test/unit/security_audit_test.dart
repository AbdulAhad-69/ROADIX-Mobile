import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/app/router/app_routes.dart';
import 'package:roadix_mobile/src/app/router/route_guards.dart';

void main() {
  group('Overhaul Security & Architecture Audit Invariants', () {
    test('Router auth guards require authentication for /sos, /home, and /mechanic', () {
      expect(AppRoutes.publicPaths.contains(AppRoutes.sos), isFalse);
      expect(
        computeAuthRedirect(
          currentPath: AppRoutes.sos,
          isSignedIn: false,
          userRole: null,
        ),
        equals(AppRoutes.login),
      );
      expect(
        computeAuthRedirect(
          currentPath: AppRoutes.home,
          isSignedIn: false,
          userRole: null,
        ),
        equals(AppRoutes.login),
      );
      expect(
        computeAuthRedirect(
          currentPath: AppRoutes.mechanic,
          isSignedIn: true,
          userRole: 'motorist',
        ),
        equals(AppRoutes.home),
      );
      expect(
        computeAuthRedirect(
          currentPath: AppRoutes.mechanic,
          isSignedIn: true,
          userRole: 'mechanic',
        ),
        isNull,
      );
    });

    test('Production lib/ contains zero DemoSession bypasses or simulation shortcuts', () {
      final libFiles = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList();

      expect(libFiles, isNotEmpty);
      for (final file in libFiles) {
        final content = file.readAsStringSync();
        expect(
          content.contains('DemoSession'),
          isFalse,
          reason: '${file.path} must not reference DemoSession',
        );
        expect(
          content.contains('_simulateAdminVerification'),
          isFalse,
          reason: '${file.path} must not contain simulated admin verification',
        );
        expect(
          content.contains('_simulateDemoMechanicAcceptance'),
          isFalse,
          reason: '${file.path} must not contain simulated mechanic acceptance',
        );
        expect(
          content.contains('signInWithGoogleFallback'),
          isFalse,
          reason: '${file.path} must not contain fallback impersonation',
        );
      }
    });

    test('AppRouter relies strictly on canonical getAccountContext (never userMetadata or appMetadata)', () {
      final routerSource =
          File('lib/src/app/router/app_router.dart').readAsStringSync();
      expect(routerSource.contains('userMetadata'), isFalse);
      expect(routerSource.contains('appMetadata'), isFalse);
      expect(routerSource.contains('getAccountContext'), isTrue);
    });

    test('Web-critical services avoid dart:io HttpClient and guard mobile File paths with kIsWeb', () {
      for (final path in [
        'lib/src/core/services/cloudinary_service.dart',
        'lib/src/core/services/geocoding_service.dart',
      ]) {
        final content = File(path).readAsStringSync();
        expect(
          content.contains("import 'dart:io'"),
          isFalse,
          reason: '$path must be Flutter Web compatible without dart:io',
        );
      }
      final pdfService =
          File('lib/src/core/services/invoice_pdf_service.dart').readAsStringSync();
      expect(pdfService.contains('kIsWeb'), isTrue);
      expect(pdfService.contains('XFile.fromData'), isTrue);
    });

    test('Migration 10 enforces quote acceptance, FK indexes, and submit_mechanic_verification RPC', () {
      final m10 = File(
        'supabase/migrations/20261204000010_add_indexes_verification_rpc_and_postgis_rls.sql',
      ).readAsStringSync();
      expect(m10.contains('submit_mechanic_verification'), isTrue);
      expect(m10.contains('service_requests_update_authorized'), isTrue);
      expect(m10.contains('spatial_ref_sys'), isTrue);
      expect(m10.contains("status = 'accepted'"), isTrue);
    });
  });
}
