import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/app/config/app_config.dart';
import 'package:roadix_mobile/src/core/services/aamarpay_service.dart';
import 'package:roadix_mobile/src/features/dispatch/presentation/screens/sslcommerz_checkout_screen.dart';
import 'package:roadix_mobile/src/features/dispatch/presentation/widgets/dispatch_settlement_sheet.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('Phase 8: aamarPay Sandbox Config & Customer Validation', () {
    test('AppConfig exposes non-secret aamarPay sandbox endpoints only', () {
      expect(AppConfig.aamarPayIsSandbox, isTrue);
      expect(AppConfig.aamarPayBaseUrl, equals('https://sandbox.aamarpay.com'));
      expect(
        AppConfig.aamarPayPaymentUrl,
        equals('https://sandbox.aamarpay.com/jsonpost.php'),
      );
    });

    test('AamarPayCustomerInfo rejects blank and placeholder values', () {
      const placeholder = AamarPayCustomerInfo(
        fullName: 'Roadside Motorist',
        email: 'not-an-email',
        phone: '+8801700000000',
      );
      expect(placeholder.isComplete, isFalse);
      expect(
        placeholder.missingFields,
        containsAll(['full_name', 'email', 'phone']),
      );

      const valid = AamarPayCustomerInfo(
        fullName: 'Tanvir Ahmed',
        email: 'tanvir@roadix.test',
        phone: '+8801711223344',
      );
      expect(valid.isComplete, isTrue);
      expect(valid.missingFields, isEmpty);
    });
  });

  group('Phase 8: AamarPayService Initiation & Verification', () {
    const validCustomer = AamarPayCustomerInfo(
      fullName: 'Tanvir Ahmed',
      email: 'tanvir@roadix.test',
      phone: '+8801711223344',
    );

    test('initiateSession fails fast before invoking backend when profile is incomplete', () async {
      var called = false;
      final service = AamarPayService(
        invoker: (_, _) async {
          called = true;
          return (status: 200, data: {});
        },
      );

      final result = await service.initiateSession(
        requestId: '33333333-3333-4333-8333-333333333333',
        customer: const AamarPayCustomerInfo(fullName: '', email: '', phone: ''),
      );

      expect(called, isFalse);
      expect(result.isSuccess, isFalse);
      expect(result.missingFields, equals(['full_name', 'email', 'phone']));
    });

    test('initiateSession returns HTTPS payment URL on 200 and blocks insecure URLs', () async {
      final okService = AamarPayService(
        invoker: (fn, body) async {
          expect(fn, equals('aamarpay-init'));
          expect(body['customer_email'], equals('tanvir@roadix.test'));
          return (
            status: 200,
            data: {
              'transaction_id': 'tx-1',
              'gateway_transaction_id': 'RDX-AMP-SBX-1234',
              'payment_url': 'https://sandbox.aamarpay.com/paynow.php?track=1',
            },
          );
        },
      );

      final ok = await okService.initiateSession(
        requestId: '33333333-3333-4333-8333-333333333333',
        customer: validCustomer,
      );
      expect(ok.isSuccess, isTrue);
      expect(ok.gatewayTransactionId, equals('RDX-AMP-SBX-1234'));
      expect(ok.paymentUrl, startsWith('https://sandbox.aamarpay.com/'));

      final badService = AamarPayService(
        invoker: (_, _) async => (
          status: 200,
          data: {
            'transaction_id': 'tx-2',
            'gateway_transaction_id': 'RDX-AMP-SBX-9999',
            'payment_url': 'http://insecure.example/pay',
          },
        ),
      );
      final bad = await badService.initiateSession(
        requestId: '33333333-3333-4333-8333-333333333333',
        customer: validCustomer,
      );
      expect(bad.isSuccess, isFalse);
      expect(bad.errorMessage, contains('invalid checkout URL'));
    });

    test('verifyPayment maps completed, pending, failed, and FunctionException states safely', () async {
      final completed = await AamarPayService(
        invoker: (fn, _) async {
          expect(fn, equals('aamarpay-verify'));
          return (
            status: 200,
            data: {
              'ok': true,
              'status': 'completed',
              'idempotent': true,
              'transaction_id': 'tx-1',
              'gateway_transaction_id': 'RDX-AMP-SBX-1',
            },
          );
        },
      ).verifyPayment(requestId: 'req-1', gatewayTransactionId: 'RDX-AMP-SBX-1');
      expect(completed.isCompleted, isTrue);
      expect(completed.idempotent, isTrue);

      final pending = await AamarPayService(
        invoker: (_, _) async => (
          status: 202,
          data: {'ok': false, 'status': 'pending', 'message': 'Awaiting confirmation.'},
        ),
      ).verifyPayment(requestId: 'req-1', gatewayTransactionId: 'RDX-AMP-SBX-1');
      expect(pending.isPending, isTrue);

      final failed = await AamarPayService(
        invoker: (_, _) async => throw FunctionException(
          status: 400,
          details: {'error': 'Payment verification mismatch.'},
        ),
      ).verifyPayment(requestId: 'req-1', gatewayTransactionId: 'RDX-AMP-SBX-1');
      expect(failed.isFailed, isTrue);
      expect(failed.message, equals('Payment verification mismatch.'));

      final transient = await AamarPayService(
        invoker: (_, _) async => throw FunctionException(
          status: 504,
          details: {'error': 'Payment verification timed out.'},
        ),
      ).verifyPayment(requestId: 'req-1', gatewayTransactionId: 'RDX-AMP-SBX-1');
      expect(transient.isPending, isTrue);
    });
  });

  group('Phase 8: Callback Classification & Settlement Sheet UI', () {
    test('classifySslcommerzUrl routes aamarPay pending/success/failed/cancelled callbacks', () {
      final pending = classifySslcommerzUrl(
        'io.supabase.roadix://payment-callback?gateway=aamarpay&status=pending&tran_id=RDX-AMP-1',
      );
      expect(pending.action, equals(SslcommerzNavigationAction.completeSuccess));
      expect(pending.tranId, equals('RDX-AMP-1'));

      final cancelled = classifySslcommerzUrl(
        'io.supabase.roadix://payment-callback?gateway=aamarpay&status=cancelled&tran_id=RDX-AMP-1',
      );
      expect(cancelled.action, equals(SslcommerzNavigationAction.completeCancelled));
    });

    testWidgets('DispatchSettlementSheet offers aamarPay alongside SSLCommerz and prompts missing details', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DispatchSettlementSheet(
                requestId: 'req-1',
                requestCode: 'RDX-100',
                quotation: const {
                  'id': 'q-1',
                  'diagnostic_fee': 300.0,
                  'labor_fee': 400.0,
                  'parts_fee': 0.0,
                  'total_amount': 700.0,
                },
                vehicleType: 'Passenger Car',
                licensePlate: 'DM-GA-11-2233',
                assignedMechanic: const {'full_name': 'Karim', 'workshop_name': 'AutoFix'},
                customerName: '',
                customerPhone: '',
                customerEmail: '',
                onCashSettled: () {},
                onSslcommerzSettled: () {},
                onAamarPaySettled: () {},
                onPendingIpn: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('aamarPay'), findsOneWidget);
      expect(find.text('Cash Settlement'), findsOneWidget);
      expect(find.text('Legacy fallback (SSLCommerz):'), findsOneWidget);
      expect(find.text('PAY ৳ 700 VIA AAMARPAY'), findsOneWidget);
      expect(find.textContaining('Complete your full name, valid email address, valid phone number'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Full Name'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Email Address'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Phone Number'), findsOneWidget);

      await tester.tap(find.text('bKash'));
      await tester.pumpAndSettle();

      expect(find.text('PAY ৳ 700 VIA SSLCOMMERZ'), findsOneWidget);
    });
  });
}
