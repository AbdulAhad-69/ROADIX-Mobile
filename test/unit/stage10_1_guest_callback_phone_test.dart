import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/core/network/supabase_service.dart';

void main() {
  group('Stage 10.1 — Guest SOS callback phone isolation', () {
    late SupabaseService service;

    setUp(() {
      service = SupabaseService.forTesting();
      service.clearGuestCallbackPhone();
    });

    tearDown(() {
      service.clearGuestCallbackPhone();
    });

    test('Guest SOS with callback phone omits profiles.phone and passes p_callback_phone', () {
      service.setGuestCallbackPhone('01711223344');
      expect(service.guestCallbackPhone, '+8801711223344');

      final profileFields = SupabaseService.buildProfileWriteFields(
        fullName: 'Guest Motorist',
        phone: service.guestCallbackPhone,
        avatarUrl: 'https://example.com/should-not-write.png',
        isAnonymous: true,
      );
      expect(profileFields, equals({'full_name': 'Guest Motorist'}));
      expect(profileFields.containsKey('phone'), isFalse);
      expect(profileFields.containsKey('avatar_url'), isFalse);

      final rpcParams = SupabaseService.buildCreateServiceRequestParams(
        breakdownLat: 23.8759,
        breakdownLng: 90.3795,
        breakdownAddress: 'Uttara, Dhaka',
        vehicleType: 'Passenger Car',
        licensePlate: 'GUEST-1',
        faultType: 'Battery Dead',
        callbackPhone: service.guestCallbackPhone,
      );
      expect(rpcParams['p_callback_phone'], equals('+8801711223344'));
    });

    test('Guest SOS without callback phone leaves guestCallbackPhone null and omits p_callback_phone', () {
      service.setGuestCallbackPhone('   ');
      expect(service.guestCallbackPhone, isNull);

      final rpcParams = SupabaseService.buildCreateServiceRequestParams(
        breakdownLat: 23.8759,
        breakdownLng: 90.3795,
        breakdownAddress: 'Uttara, Dhaka',
        vehicleType: 'Motorcycle',
        licensePlate: 'GUEST-2',
        faultType: 'Flat Tire',
        callbackPhone: service.guestCallbackPhone,
      );
      expect(rpcParams.containsKey('p_callback_phone'), isFalse);
    });

    test('Duplicate phone belonging to existing Motorist is never written to profiles.phone by guest', () {
      const existingMotoristPhone = '+8801711223344';

      // Registered motorist keeps normal profile phone handling.
      final motoristFields = SupabaseService.buildProfileWriteFields(
        fullName: 'Registered Motorist',
        phone: '01711223344',
        avatarUrl: 'https://example.com/avatar.png',
        isAnonymous: false,
      );
      expect(motoristFields['phone'], equals(existingMotoristPhone));
      expect(motoristFields['avatar_url'], equals('https://example.com/avatar.png'));

      // Anonymous guest supplying the exact same phone never touches profiles.phone.
      final guestFields = SupabaseService.buildProfileWriteFields(
        fullName: 'Guest Motorist',
        phone: existingMotoristPhone,
        isAnonymous: true,
      );
      expect(guestFields.containsKey('phone'), isFalse);

      // Guest callback phone goes strictly to service_requests RPC parameter.
      final guestRpcParams = SupabaseService.buildCreateServiceRequestParams(
        breakdownLat: 23.8759,
        breakdownLng: 90.3795,
        breakdownAddress: 'Banani, Dhaka',
        vehicleType: 'Passenger Car',
        licensePlate: 'DUP-1',
        faultType: 'Engine Overheat',
        callbackPhone: existingMotoristPhone,
      );
      expect(guestRpcParams['p_callback_phone'], equals(existingMotoristPhone));
    });

    test('Returning anonymous sessions clear prior callback phone cleanly', () {
      service.setGuestCallbackPhone('01711223344');
      expect(service.guestCallbackPhone, '+8801711223344');

      service.clearGuestCallbackPhone();
      expect(service.guestCallbackPhone, isNull);

      service.setGuestCallbackPhone('01899887766');
      expect(service.guestCallbackPhone, '+8801899887766');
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

    test('Migration 14 preserves security invariants for callback_phone and anonymous profiles', () {
      final sql = File(
        'supabase/migrations/20261223000014_guest_callback_phone_rpc.sql',
      ).readAsStringSync();

      expect(sql, contains('SECURITY DEFINER'));
      expect(sql, contains("SET search_path TO 'public', 'pg_temp'"));
      expect(sql, contains('p_callback_phone TEXT DEFAULT NULL'));
      expect(sql, contains('Guest emergency request limit reached'));
      expect(sql, contains('NEW.callback_phone IS DISTINCT FROM OLD.callback_phone'));
      expect(
        sql,
        contains('((NOT public.is_anonymous_user()) OR (phone IS NULL AND avatar_url IS NULL))'),
      );
      expect(sql, contains('FROM PUBLIC, anon'));
      expect(sql, contains('TO authenticated, service_role'));
    });

    test('LoginScreen guest flow never passes callback phone to createOrUpdateProfile', () {
      final loginSrc = File(
        'lib/src/features/auth/presentation/screens/login_screen.dart',
      ).readAsStringSync();
      expect(loginSrc, contains('db.setGuestCallbackPhone(phone);'));
      expect(loginSrc, contains("await db.createOrUpdateProfile(fullName: 'Guest Motorist');"));
      expect(loginSrc, contains('phone: user.isAnonymous ? null : user.phone,'));
    });
  });
}
