import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/core/network/supabase_service.dart';

void main() {
  group('Stage 10.1 — Callback phone helpers & Guest Login removal', () {
    test('buildProfileWriteFields omits phone and avatar_url when isAnonymous is true', () {
      final anonFields = SupabaseService.buildProfileWriteFields(
        fullName: 'Guest Motorist',
        phone: '+8801711223344',
        avatarUrl: 'https://example.com/should-not-write.png',
        isAnonymous: true,
      );
      expect(anonFields, equals({'full_name': 'Guest Motorist'}));
      expect(anonFields.containsKey('phone'), isFalse);
      expect(anonFields.containsKey('avatar_url'), isFalse);

      final motoristFields = SupabaseService.buildProfileWriteFields(
        fullName: 'Registered Motorist',
        phone: '01711223344',
        avatarUrl: 'https://example.com/avatar.png',
        isAnonymous: false,
      );
      expect(motoristFields['phone'], equals('+8801711223344'));
      expect(motoristFields['avatar_url'], equals('https://example.com/avatar.png'));
    });

    test('buildCreateServiceRequestParams keeps optional p_callback_phone backward-compatible', () {
      final withPhone = SupabaseService.buildCreateServiceRequestParams(
        breakdownLat: 23.8759,
        breakdownLng: 90.3795,
        breakdownAddress: 'Uttara, Dhaka',
        vehicleType: 'Passenger Car',
        licensePlate: 'DHA-1',
        faultType: 'Battery Dead',
        callbackPhone: '01711223344',
      );
      expect(withPhone['p_callback_phone'], equals('+8801711223344'));

      final withoutPhone = SupabaseService.buildCreateServiceRequestParams(
        breakdownLat: 23.8759,
        breakdownLng: 90.3795,
        breakdownAddress: 'Uttara, Dhaka',
        vehicleType: 'Motorcycle',
        licensePlate: 'DHA-2',
        faultType: 'Flat Tire',
        callbackPhone: '   ',
      );
      expect(withoutPhone.containsKey('p_callback_phone'), isFalse);
    });

    test('resolveRescueContactPhone prefers profiles.phone and falls back to callback_phone', () {
      expect(
        SupabaseService.resolveRescueContactPhone(
          profilePhone: '+8801711223344',
          callbackPhone: '+8801899887766',
        ),
        '+8801711223344',
      );
      expect(
        SupabaseService.resolveRescueContactPhone(
          profilePhone: '',
          callbackPhone: '+8801899887766',
        ),
        '+8801899887766',
      );
      expect(
        SupabaseService.resolveRescueContactPhone(
          profilePhone: null,
          callbackPhone: '  +8801899887766  ',
        ),
        '+8801899887766',
      );
      expect(
        SupabaseService.resolveRescueContactPhone(
          profilePhone: null,
          callbackPhone: null,
        ),
        '',
      );
    });

    test('Historical Migration 14 remains intact and untouched', () {
      final sql = File(
        'supabase/migrations/20261223000014_guest_callback_phone_rpc.sql',
      ).readAsStringSync();

      expect(sql, contains('SECURITY DEFINER'));
      expect(sql, contains("SET search_path TO 'public', 'pg_temp'"));
      expect(sql, contains('p_callback_phone TEXT DEFAULT NULL'));
      expect(sql, contains('NEW.callback_phone IS DISTINCT FROM OLD.callback_phone'));
      expect(sql, contains('FROM PUBLIC, anon'));
      expect(sql, contains('TO authenticated, service_role'));
    });

    test('LoginScreen and SupabaseService contain no active guest login entrypoints', () {
      final loginSrc = File(
        'lib/src/features/auth/presentation/screens/login_screen.dart',
      ).readAsStringSync();
      final serviceSrc = File(
        'lib/src/core/network/supabase_service.dart',
      ).readAsStringSync();

      expect(loginSrc, isNot(contains('signInAnonymously')));
      expect(loginSrc, isNot(contains('Continue as Guest')));
      expect(loginSrc, isNot(contains('_openGuestEmergencySheet')));
      expect(loginSrc, isNot(contains('setGuestCallbackPhone')));
      expect(serviceSrc, isNot(contains('Future<AuthResponse> signInAnonymously')));
      expect(serviceSrc, isNot(contains('setGuestCallbackPhone')));
      expect(serviceSrc, isNot(contains('clearGuestCallbackPhone')));
      expect(serviceSrc, isNot(contains('_guestCallbackPhone')));
      expect(serviceSrc, isNot(contains('get guestCallbackPhone')));
    });
  });
}
