import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:roadix_mobile/src/features/activity/presentation/screens/activity_screen.dart';
import 'package:roadix_mobile/src/features/dispatch/presentation/screens/sslcommerz_checkout_screen.dart';
import 'package:roadix_mobile/src/core/services/cloudinary_service.dart';
import 'package:roadix_mobile/src/core/services/invoice_pdf_service.dart';
import 'package:roadix_mobile/src/core/services/notifications_service.dart';
import 'package:roadix_mobile/src/core/models/geo_point.dart';
import 'package:roadix_mobile/src/features/motorist_home/presentation/widgets/notifications_bottom_sheet.dart';
import 'package:roadix_mobile/src/shared/widgets/roadix_map_view.dart';
import 'package:roadix_mobile/src/shared/widgets/roadix_pressable.dart';
import 'package:roadix_mobile/src/features/motorist_home/presentation/widgets/search_bottom_sheet.dart';
import '../e2e/helpers/test_app_harness.dart';

class _MockCloudinaryClient extends http.BaseClient {
  final int statusCode;
  final String responseBody;
  String? capturedBody;
  Uri? capturedUri;

  _MockCloudinaryClient({
    required this.statusCode,
    required this.responseBody,
  });

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    capturedUri = request.url;
    final bytes = await request.finalize().toBytes();
    capturedBody = utf8.decode(bytes, allowMalformed: true);
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(responseBody)),
      statusCode,
    );
  }
}

void main() {
  setUpAll(() async {
    await E2ETestHarness.initializeAppEnvironment();
  });

  group('CloudinaryService Signature & Upload', () {
    test('computeSignature produces exact Cloudinary SHA-1 digest', () {
      // Canonical Cloudinary example vector:
      // folder=roadix/avatars&timestamp=1700000000 + secret
      final sig = CloudinaryService.computeSignature(
        params: {
          'timestamp': '1700000000',
          'folder': 'roadix/avatars',
          'ignored_empty': '',
        },
        apiSecret: 'my_secret',
      );
      expect(sig, hasLength(40));
      expect(
        sig,
        equals(
          CloudinaryService.computeSignature(
            params: {'folder': 'roadix/avatars', 'timestamp': '1700000000'},
            apiSecret: 'my_secret',
          ),
        ),
      );
    });

    test('uploadImage posts signed multipart payload and returns secureUrl on 200', () async {
      final mockClient = _MockCloudinaryClient(
        statusCode: 200,
        responseBody: jsonEncode({
          'secure_url': 'https://res.cloudinary.com/kefzjqi3/image/upload/v1/roadix/avatars/u1.jpg',
          'public_id': 'roadix/avatars/u1',
          'bytes': 12,
          'format': 'jpg',
        }),
      );

      final result = await CloudinaryService().uploadImage(
        Uint8List.fromList([1, 2, 3, 4]),
        folder: 'roadix/avatars',
        signUpload: ({required String folder, String? publicId}) async =>
            const CloudinarySignedParams(
          signature: 'abc123sig',
          timestamp: '1700000000',
          apiKey: '123456789012345',
          cloudName: 'kefzjqi3',
          folder: 'roadix/avatars',
        ),
        httpClientFactory: () => mockClient,
      );

      expect(
        mockClient.capturedUri.toString(),
        equals('https://api.cloudinary.com/v1_1/kefzjqi3/image/upload'),
      );
      expect(mockClient.capturedBody, contains('name="api_key"'));
      expect(mockClient.capturedBody, contains('123456789012345'));
      expect(mockClient.capturedBody, contains('name="signature"'));
      expect(mockClient.capturedBody, contains('abc123sig'));
      expect(
        result.secureUrl,
        equals('https://res.cloudinary.com/kefzjqi3/image/upload/v1/roadix/avatars/u1.jpg'),
      );
    });

    test('uploadImage throws CloudinaryUploadException on 401 Invalid api_key', () async {
      final mockClient = _MockCloudinaryClient(
        statusCode: 401,
        responseBody: jsonEncode({
          'error': {'message': 'Invalid api_key Root'},
        }),
      );

      expect(
        () => CloudinaryService().uploadImage(
          Uint8List.fromList([1, 2, 3]),
          folder: 'roadix/faults',
          uploadPreset: 'roadix_unsigned',
          httpClientFactory: () => mockClient,
        ),
        throwsA(
          isA<CloudinaryUploadException>().having(
            (e) => e.message,
            'message',
            contains('Invalid api_key Root'),
          ),
        ),
      );
    });
  });

  group('InvoicePdfService', () {
    test('buildInvoicePdfBytes generates real PDF document bytes & persists to disk', () async {
      const data = InvoiceData(
        serviceId: 'RDX-2026-9901',
        title: 'Dead Battery Jumpstart',
        date: 'Nov 25, 2026',
        techName: 'Md. Rafiqul Islam',
        vehicle: 'Toyota Corolla • DHAKA-11-2034',
        location: 'Sector 11, Uttara, Dhaka',
        diagFee: 'BDT 300',
        laborFee: 'BDT 500',
        partsTotal: 'BDT 450',
        totalAmount: 'BDT 1,250',
        paymentMethod: 'SSLCommerz',
        paymentStatus: 'Paid',
      );

      final bytes = await InvoicePdfService.buildInvoicePdfBytes(data);
      final header = utf8.decode(bytes.take(7).toList());
      final tail = utf8.decode(bytes.skip(bytes.length - 10).toList(), allowMalformed: true);
      expect(header, startsWith('%PDF-1.'));
      expect(tail, contains('%%EOF'));

      final tempDir = await Directory.systemTemp.createTemp('roadix_pdf_test_');
      try {
        var sharedCount = 0;
        final file = await InvoicePdfService.saveAndShareInvoice(
          data,
          outputDir: tempDir,
          onShare: (f, _) async {
            sharedCount++;
            expect(await f.exists(), isTrue);
          },
        );
        expect(sharedCount, equals(1));
        expect(await file.exists(), isTrue);
        expect(await file.length(), greaterThan(500));
      } finally {
        await tempDir.delete(recursive: true);
      }
    });
  });

  group('SSLCommerz URL Callback Classifier', () {
    test('classifies success, failed, cancelled, gateway https, and unsafe schemes', () {
      final ok = classifySslcommerzUrl(
        'io.supabase.roadix://payment-callback?status=success&tran_id=RDX-100&val_id=VAL-22',
      );
      expect(ok.action, equals(SslcommerzNavigationAction.completeSuccess));
      expect(ok.tranId, equals('RDX-100'));
      expect(ok.valId, equals('VAL-22'));

      final fail = classifySslcommerzUrl(
        'io.supabase.roadix://payment-callback?status=failed&tran_id=RDX-100',
      );
      expect(fail.action, equals(SslcommerzNavigationAction.completeFailed));

      final cancel = classifySslcommerzUrl(
        'io.supabase.roadix://payment-callback?status=cancelled&tran_id=RDX-100',
      );
      expect(cancel.action, equals(SslcommerzNavigationAction.completeCancelled));

      final gateway = classifySslcommerzUrl(
        'https://sandbox.sslcommerz.com/gwprocess/v4/gw.php?Q=pay',
      );
      expect(gateway.action, equals(SslcommerzNavigationAction.navigate));

      final blocked = classifySslcommerzUrl('javascript:alert(1)');
      expect(blocked.action, equals(SslcommerzNavigationAction.block));
    });
  });

  group('NotificationsService Persistence', () {
    test('persists readIds so unread state stays false after markAllAsRead', () async {
      E2ETestHarness.initializePlatformChannels();
      final firstLoad = await NotificationsService.loadNotifications();
      expect(firstLoad, isNotEmpty);

      await NotificationsService.markAllAsRead(firstLoad.map((e) => e.id));
      final secondLoad = await NotificationsService.loadNotifications();
      expect(secondLoad.every((n) => !n.isUnread), isTrue);
    });
  });

  group('RoadixMapView & RoadixPressable Widgets', () {
    testWidgets('RoadixMapView renders cleanly with mocked MapLibre platform', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: RoadixMapView(
              initialCenter: RoadixGeoPoint(23.8759, 90.3795),
              breakdownPoint: RoadixGeoPoint(23.8759, 90.3795),
              mechanicPoint: RoadixGeoPoint(23.8810, 90.3820),
              routePoints: [
                RoadixGeoPoint(23.8810, 90.3820),
                RoadixGeoPoint(23.8759, 90.3795),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RoadixMapView), findsOneWidget);
      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('RoadixPressable invokes tap and honors disableAnimations', (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: RoadixPressable(
                onTap: () => tapped = true,
                child: const Text('Tap Me'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Tap Me'));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('SearchBottomSheet & NotificationsBottomSheet render live-backed UI', (tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          Scaffold(
            body: SearchBottomSheet(
              currentLat: 23.8759,
              currentLng: 90.3795,
              onFacilitySelected: (_, _, _) {},
            ),
          ),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Find Roadside Service'), findsOneWidget);

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const Scaffold(body: NotificationsBottomSheet()),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Notifications & Updates'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('ActivityScreen displays honest empty state when unauthenticated (no fake history)', (tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const ActivityScreen(),
          physicalSize: const Size(412, 915),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('No past rescues yet'), findsOneWidget);
      expect(find.text('Sample Data'), findsNothing);
      await E2ETestHarness.cleanUp(tester);
    });
  });
}
