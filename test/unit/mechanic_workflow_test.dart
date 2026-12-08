import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/core/network/supabase_service.dart';
import 'package:roadix_mobile/src/features/mechanic/presentation/widgets/mechanic_earnings_history_sheet.dart';
import 'package:roadix_mobile/src/features/mechanic/presentation/widgets/mechanic_quote_sheet.dart';
import 'package:roadix_mobile/src/features/mechanic/presentation/widgets/mechanic_verification_card.dart';
import 'package:roadix_mobile/src/features/mechanic/presentation/widgets/workshop_profile_editor_sheet.dart';

void main() {
  group('Milestone 2 Stage 1: MechanicQuoteSheet Rate Cards', () {
    testWidgets('prefills base_diagnostic_fee, renders guidance banner, and submits quotation', (WidgetTester tester) async {
      final fake = _FakeMechanicSupabaseService(
        rateCard: {
          'fault_type': 'Flat Tire',
          'vehicle_type': 'Passenger Car',
          'base_diagnostic_fee': 300.0,
          'max_diagnostic_fee': 600.0,
          'currency': 'BDT',
        },
      );
      bool sent = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MechanicQuoteSheet(
              requestId: 'req-quote-1',
              faultType: 'Flat Tire',
              vehicleType: 'Passenger Car',
              onQuotationSent: () => sent = true,
              supabaseService: fake,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Diagnostic guidance: ৳300 – ৳600 (BDT)'), findsOneWidget);
      expect(find.text('300'), findsOneWidget);

      await tester.tap(find.text('SEND QUOTATION TO MOTORIST'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(sent, isTrue);
      expect(fake.submittedQuote?['request_id'], equals('req-quote-1'));
      expect(fake.submittedQuote?['diagnostic_fee'], equals(300.0));
      expect(fake.submittedQuote?['labor_fee'], equals(500.0));
    });
  });

  group('Milestone 2 Stage 2: Private KYC Uploads, Verification & Resubmission', () {
    test('builds 5-argument RPC payload and removes Cloudinary / direct table fallback', () {
      final params = SupabaseService.buildVerificationSubmissionParams(
        nidNumber: ' 1234567890 ',
        tradeLicenseNumber: ' TRAD-2026 ',
        nidFrontUrl: 'mech-uid/nid_front_1.jpg ',
        nidBackUrl: ' mech-uid/nid_back_2.jpg',
        tradeLicenseUrl: 'mech-uid/trade_license_3.pdf ',
      );

      expect(params, equals({
        'p_nid_number': '1234567890',
        'p_trade_license_number': 'TRAD-2026',
        'p_nid_front_url': 'mech-uid/nid_front_1.jpg',
        'p_nid_back_url': 'mech-uid/nid_back_2.jpg',
        'p_trade_license_url': 'mech-uid/trade_license_3.pdf',
      }));

      final source =
          File('lib/src/core/network/supabase_service.dart').readAsStringSync();
      expect(source, contains("from('mechanic-verifications')"));
      expect(source, contains('upsert: false'));
      expect(source, isNot(contains('roadix/verifications')));
      expect(source, isNot(contains("from('mechanic_verifications').insert")));
      expect(source, isNot(contains("from('mechanic_verifications').update")));
    });

    testWidgets('displays rejected reason, pending review, and verified KYC status', (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MechanicVerificationCard(
              verificationRecord: {
                'nid_number': '1234567890',
                'trade_license_number': 'TRAD/DSCC/9911',
                'verified_at': null,
                'verified_by': 'admin-uuid-1',
                'rejection_reason': 'Trade license scan is blurry.',
              },
              onSubmitted: () async {},
            ),
          ),
        ),
      );

      expect(find.text('Verification Action Required'), findsOneWidget);
      expect(
        find.text('Rejection reason: Trade license scan is blurry.'),
        findsOneWidget,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MechanicVerificationCard(
              verificationRecord: {
                'nid_number': '1234567890',
                'trade_license_number': 'TRAD/DSCC/9911',
                'nid_front_url': 'mech-1/nid_front.jpg',
                'nid_back_url': 'mech-1/nid_back.jpg',
                'trade_license_url': 'mech-1/trade_license.pdf',
                'verified_at': null,
                'verified_by': null,
              },
              onSubmitted: () async {},
            ),
          ),
        ),
      );

      expect(find.text('Documents Under Admin Review'), findsOneWidget);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MechanicVerificationCard(
              isVerified: true,
              verificationRecord: {
                'nid_number': '1234567890',
                'trade_license_number': 'TRAD/DSCC/9911',
                'verified_at': '2026-12-01T10:00:00Z',
              },
              onSubmitted: () async {},
            ),
          ),
        ),
      );

      expect(find.text('Workshop KYC Verified'), findsOneWidget);
    });

    testWidgets('uploads private NID front/back and Trade License documents and calls 5-arg RPC', (WidgetTester tester) async {
      final fake = _FakeMechanicSupabaseService();
      bool refreshed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MechanicVerificationCard(
                verificationRecord: null,
                onSubmitted: () async => refreshed = true,
                supabaseService: fake,
                pickDocumentOverride: (String docType) async => (
                  Uint8List.fromList([1, 2, 3]),
                  docType == 'trade_license' ? 'pdf' : 'jpg',
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Submit NID & Trade License'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'National ID (NID) Number'),
        '12345678',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Workshop Trade License Number'),
        'TRAD-2026',
      );
      await tester.tap(find.text('SUBMIT FOR REVIEW'));
      await tester.pump();
      expect(find.text('Enter a valid 10–17 digit numeric NID number'), findsOneWidget);
      expect(fake.submittedVerification, isNull);

      await tester.enterText(
        find.widgetWithText(TextFormField, 'National ID (NID) Number'),
        '1234567890',
      );
      await tester.tap(find.text('SUBMIT FOR REVIEW'));
      await tester.pump();
      expect(
        find.text(
          'Please upload NID Front, NID Back, and Trade License documents before submitting.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('NID Front Photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NID Back Photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Trade License Document'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('SUBMIT FOR REVIEW'));
      await tester.pumpAndSettle();

      expect(refreshed, isTrue);
      expect(fake.uploadedDocs.length, equals(3));
      expect(fake.submittedVerification?['nid_number'], equals('1234567890'));
      expect(fake.submittedVerification?['trade_license_number'], equals('TRAD-2026'));
      expect(
        fake.submittedVerification?['nid_front_url'],
        startsWith('mech-uid-1/nid_front_'),
      );
      expect(
        fake.submittedVerification?['nid_back_url'],
        startsWith('mech-uid-1/nid_back_'),
      );
      expect(
        fake.submittedVerification?['trade_license_url'],
        startsWith('mech-uid-1/trade_license_'),
      );
    });

    testWidgets('verified resubmission warns of revocation and blocks stale docs when ID changes', (WidgetTester tester) async {
      final fake = _FakeMechanicSupabaseService();
      bool refreshed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: MechanicVerificationCard(
                isVerified: true,
                verificationRecord: {
                  'nid_number': '1234567890',
                  'trade_license_number': 'TRAD-OLD-01',
                  'nid_front_url': 'mech-uid-1/old_front.jpg',
                  'nid_back_url': 'mech-uid-1/old_back.jpg',
                  'trade_license_url': 'mech-uid-1/old_license.pdf',
                  'verified_at': '2026-12-01T10:00:00Z',
                },
                onSubmitted: () async => refreshed = true,
                supabaseService: fake,
                pickDocumentOverride: (String docType) async =>
                    (Uint8List.fromList([7, 8, 9]), 'jpg'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Update or Resubmit KYC Documents'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('immediately revokes your current Verified and On-Duty status'),
        findsOneWidget,
      );

      // Changing NID without re-uploading NID Front & Back must be blocked
      await tester.enterText(
        find.widgetWithText(TextFormField, 'National ID (NID) Number'),
        '1987654321098',
      );
      await tester.tap(find.text('RESUBMIT FOR REVIEW'));
      await tester.pump();
      expect(
        find.text(
          'Changing your NID number requires uploading fresh NID Front and NID Back documents.',
        ),
        findsOneWidget,
      );
      expect(fake.submittedVerification, isNull);

      // Re-upload fresh NID Front & Back, then verify trade license number change guard
      await tester.tap(find.text('NID Front Photo Added'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NID Back Photo Added'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Workshop Trade License Number'),
        'TRAD-NEW-99',
      );
      await tester.tap(find.text('RESUBMIT FOR REVIEW'));
      await tester.pump();
      expect(
        find.text(
          'Changing your trade license number requires uploading a fresh Trade License document.',
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Trade License Document Added'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('RESUBMIT FOR REVIEW'));
      await tester.pumpAndSettle();

      expect(refreshed, isTrue);
      expect(fake.uploadedDocs.length, equals(3));
      expect(fake.submittedVerification?['nid_number'], equals('1987654321098'));
      expect(fake.submittedVerification?['trade_license_number'], equals('TRAD-NEW-99'));
    });
  });

  group('Milestone 2 Stage 2: Workshop Profile Editor & Earnings History', () {
    testWidgets('WorkshopProfileEditorSheet saves updated workshop metadata', (WidgetTester tester) async {
      final fake = _FakeMechanicSupabaseService();
      Map<String, dynamic>? savedProfile;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WorkshopProfileEditorSheet(
              initialName: 'Old Garage',
              initialAddress: 'Mirpur 10',
              initialFaultSpecializations: const ['Flat Tire'],
              supabaseService: fake,
              onSaved: (updated) async => savedProfile = updated,
            ),
          ),
        ),
      );

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Workshop Name'),
        'Banani Rescue Garage',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Workshop Address'),
        'Road 11, Banani, Dhaka',
      );
      await tester.tap(find.text('Dead Battery'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('SAVE WORKSHOP PROFILE'));
      await tester.pumpAndSettle();

      expect(fake.updatedWorkshop?['workshop_name'], equals('Banani Rescue Garage'));
      expect(fake.updatedWorkshop?['workshop_address'], equals('Road 11, Banani, Dhaka'));
      expect(
        fake.updatedWorkshop?['specializations'],
        containsAll(['Flat Tire', 'Dead Battery']),
      );
      expect(savedProfile?['workshop_name'], equals('Banani Rescue Garage'));
    });

    testWidgets('MechanicEarningsSummary computes totals and renders service history', (WidgetTester tester) async {
      final history = [
        {
          'request_code': 'RDX-101',
          'fault_type': 'Dead Battery',
          'status': 'completed',
          'motorist_name': 'Sadia Rahman',
          'quotations': {'total_amount': 1500},
          'transactions': {
            'amount': 1500,
            'status': 'completed',
            'payment_method': 'Cash',
          },
        },
        {
          'request_code': 'RDX-102',
          'fault_type': 'Flat Tire',
          'status': 'completed',
          'motorist_name': 'Tanvir Ahmed',
          'quotations': {'total_amount': 800},
          'transactions': null,
        },
      ];

      final summary = MechanicEarningsSummary.fromHistory(history);
      expect(summary.totalEarned, equals(1500.0));
      expect(summary.pendingAmount, equals(800.0));
      expect(summary.completedCount, equals(2));
      expect(summary.settledCount, equals(1));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MechanicEarningsHistorySheet(history: history),
          ),
        ),
      );

      expect(find.text('৳1500'), findsWidgets);
      expect(find.text('৳800'), findsWidgets);
      expect(find.text('Dead Battery (RDX-101)'), findsOneWidget);
      expect(find.text('Flat Tire (RDX-102)'), findsOneWidget);
    });
  });
}

class _FakeMechanicSupabaseService extends SupabaseService {
  final Map<String, dynamic>? rateCard;
  Map<String, dynamic>? submittedQuote;
  Map<String, dynamic>? submittedVerification;
  Map<String, dynamic>? updatedWorkshop;
  final List<String> uploadedDocs = [];

  _FakeMechanicSupabaseService({this.rateCard}) : super.forTesting();

  @override
  Future<Map<String, dynamic>?> getStandardRateCard({
    required String faultType,
    required String vehicleType,
  }) async =>
      rateCard;

  @override
  Future<Map<String, dynamic>> submitQuotation({
    required String requestId,
    required double diagnosticFee,
    required double laborFee,
    required double partsFee,
    Map<String, dynamic> lineItems = const {},
  }) async {
    submittedQuote = {
      'request_id': requestId,
      'diagnostic_fee': diagnosticFee,
      'labor_fee': laborFee,
      'parts_fee': partsFee,
      'line_items': lineItems,
    };
    return {'quotation_id': 'q-1', 'total_amount': diagnosticFee + laborFee + partsFee};
  }

  @override
  Future<String> uploadVerificationDocument(
    Uint8List bytes, {
    String fileExtension = 'jpg',
    String docType = 'document',
  }) async {
    final path = 'mech-uid-1/${docType}_${uploadedDocs.length + 1}.$fileExtension';
    uploadedDocs.add(path);
    return path;
  }

  @override
  Future<Map<String, dynamic>> submitMechanicVerification({
    required String nidNumber,
    required String tradeLicenseNumber,
    String? nidFrontUrl,
    String? nidBackUrl,
    String? tradeLicenseUrl,
  }) async {
    submittedVerification = {
      'nid_number': nidNumber,
      'trade_license_number': tradeLicenseNumber,
      'nid_front_url': nidFrontUrl,
      'nid_back_url': nidBackUrl,
      'trade_license_url': tradeLicenseUrl,
    };
    return {'verification_id': 'v-1', 'status': 'pending_review'};
  }

  @override
  Future<Map<String, dynamic>> updateMechanicWorkshopProfile({
    required String workshopName,
    required String workshopAddress,
    required List<String> faultSpecializations,
    List<String>? vehicleSpecializations,
  }) async {
    updatedWorkshop = {
      'workshop_name': workshopName,
      'workshop_address': workshopAddress,
      'specializations': faultSpecializations,
      'vehicle_specializations': ?vehicleSpecializations,
    };
    return updatedWorkshop!;
  }
}
