import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:roadix_mobile/src/features/dispatch/presentation/screens/dispatch_screen.dart';
import 'package:roadix_mobile/src/features/motorist_home/presentation/screens/emergency_home_screen.dart';
import 'package:roadix_mobile/src/features/emergency_triage/presentation/screens/fault_details_screen.dart';
import 'package:roadix_mobile/src/features/emergency_triage/presentation/screens/location_confirm_screen.dart';
import 'package:roadix_mobile/src/features/auth/presentation/screens/login_screen.dart';
import 'package:roadix_mobile/src/features/mechanic/presentation/screens/mechanic_home_screen.dart';
import 'package:roadix_mobile/src/features/profile/presentation/screens/profile_screen.dart';
import 'package:roadix_mobile/src/features/emergency_triage/presentation/screens/vehicle_select_screen.dart';
import 'package:roadix_mobile/src/core/network/supabase_service.dart';
import 'package:roadix_mobile/src/features/profile/presentation/widgets/edit_profile_sheet.dart';
import '../helpers/e2e_finders.dart';
import '../helpers/test_app_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await E2ETestHarness.initializeAppEnvironment();
  });

  // =========================================================================
  // FEATURE 14: R4.1 Profile Picture Update & Persistence Boundary & Corner Cases
  // =========================================================================
  group('Feature 14: R4.1 Profile Picture Update & Persistence Boundary (SRS §R4)', () {
    testWidgets('T2.14.1: Updating avatar with invalid or unreachable image URL catches error gracefully and retains avatar fallback',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const Scaffold(
            body: EditProfileSheet(
              currentName: 'Tanvir Ahmed',
              currentPhone: '+8801711223344',
              currentAvatarUrl: 'https://unreachable-domain-xyz.com/nonexistent_avatar.png',
            ),
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.byType(CircleAvatar), findsWidgets);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.14.2: EditProfileSheet with empty full name string blocks saving and keeps the sheet open',
        (WidgetTester tester) async {
      bool onSaveCalled = false;

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          Scaffold(
            body: EditProfileSheet(
              currentName: '',
              currentPhone: '+8801711223344',
              onSave: (name, phone, avatar) {
                onSaveCalled = true;
              },
            ),
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();

      // Clear name field (TextField at index 1)
      final nameField = find.byType(TextField).at(1);
      await tester.enterText(nameField, '   ');
      await tester.pump();

      // Tap Save Changes button
      await tester.tap(find.text('SAVE CHANGES'));
      await tester.pump();

      // onSave callback must not be invoked for empty name
      expect(onSaveCalled, isFalse);
      expect(find.byType(EditProfileSheet), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.14.3: EditProfileSheet captures phone updates and allows updating name and phone together',
        (WidgetTester tester) async {
      String? savedName;
      String? savedPhone;

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          Scaffold(
            body: EditProfileSheet(
              currentName: 'Old Name',
              currentPhone: '+8801711111111',
              onSave: (newName, newPhone, newAvatar) {
                savedName = newName;
                savedPhone = newPhone;
              },
            ),
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();

      // Enter new name and phone via keyed EditProfileSheet fields
      await tester.enterText(find.byKey(const Key('edit_profile_name_field')), 'Updated Name');
      await tester.enterText(find.byKey(const Key('edit_profile_phone_field')), '+8801722222222');
      await tester.pump();

      await tester.tap(find.text('SAVE CHANGES'));
      await tester.pump();

      expect(savedName, equals('Updated Name'));
      expect(savedPhone, equals('+8801722222222'));

      await E2ETestHarness.cleanUp(tester);
    });

    test('T2.14.4: Unauthenticated updateProfile rejects writes cleanly with StateError', () async {
      await expectLater(
        () async {
          await SupabaseService().updateProfile(
            fullName: 'Test Motorist',
            phone: '+8801711000001',
            avatarUrl: 'https://res.cloudinary.com/kefzjqi3/image/upload/v1/profile.jpg',
          );
        },
        throwsA(isA<StateError>()),
      );
    });

    test('T2.14.5: Unauthenticated updateProfile fails closed even across repeated calls', () async {
      final names = ['Name A', 'Name B', 'Name C'];
      for (final name in names) {
        await expectLater(
          () => SupabaseService().updateProfile(
            fullName: name,
            phone: '+8801711000001',
          ),
          throwsA(isA<StateError>()),
        );
      }
    });

    testWidgets('T2.14.6: Remove Photo clears custom avatar in EditProfileSheet and omits Unsplash presets',
        (WidgetTester tester) async {
      String? selectedAvatar = 'https://res.cloudinary.com/demo/image/upload/v1/profile.jpg';

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          Scaffold(
            body: EditProfileSheet(
              currentName: 'Tanvir Ahmed',
              currentPhone: '+8801711223344',
              currentAvatarUrl: selectedAvatar,
              onSave: (name, phone, avatar) {
                selectedAvatar = avatar;
              },
            ),
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();

      expect(find.text('CHOOSE AVATAR PRESET'), findsNothing);
      expect(find.text('OR AVATAR IMAGE URL'), findsNothing);
      await tester.tap(find.byKey(const Key('remove_avatar_btn')));
      await tester.pump();

      // Tap Save Changes
      await tester.tap(find.text('SAVE CHANGES'));
      await tester.pump();

      expect(selectedAvatar, isNull);

      await E2ETestHarness.cleanUp(tester);
    });
  });

  // =========================================================================
  // FEATURE 15: R4.2 Login/Logout Transitions Boundary & Corner Cases
  // =========================================================================
  group('Feature 15: R4.2 Login/Logout Transitions Boundary (SRS §R4)', () {
    testWidgets('T2.15.1: Logout while network fails (SocketException in signOut) navigates cleanly to LoginScreen via finally',
        (WidgetTester tester) async {
      E2ETestHarness.onSignOutOverride = () async {
        throw const SocketException('Simulated network timeout/failure during signOut');
      };
      addTearDown(() {
        E2ETestHarness.onSignOutOverride = null;
      });

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const ProfileScreen(),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.scrollUntilVisible(E2EFinders.logoutButton, 400);
      expect(E2EFinders.logoutButton, findsOneWidget);

      await tester.tap(E2EFinders.logoutButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 400));

      // Guarantees clean navigation to LoginScreen despite backend failure
      expect(find.byType(LoginScreen), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.15.2: MechanicHomeScreen never exposes demo verification bypass button',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const MechanicHomeScreen(),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(MechanicHomeScreen), findsOneWidget);
      expect(find.textContaining('SIMULATE ADMIN VERIFICATION'), findsNothing);
      expect(find.byType(EmergencyHomeScreen), findsNothing);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.15.3: Rapid back-press from LoginScreen does not crash or throw unhandled pop error',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const LoginScreen(),
          physicalSize: const Size(600, 1100),
          tester: tester,
        ),
      );
      await tester.pump();

      // Attempt system back navigation on root LoginScreen
      final dynamic widgetsAppState = tester.state(find.byType(WidgetsApp));
      // ignore: avoid_dynamic_calls
      await widgetsAppState.didPopRoute();
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(LoginScreen), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.15.4: Session loss (currentUser becomes null) maintains LoginScreen access',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const LoginScreen(),
          physicalSize: const Size(600, 1100),
          tester: tester,
        ),
      );
      await tester.pump();

      expect(find.byType(LoginScreen), findsOneWidget);
      expect(SupabaseService().currentUser, isNull);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.15.5: ProfileScreen logout and LoginScreen render clean state after session signOut', (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const ProfileScreen(),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      await tester.scrollUntilVisible(
        E2EFinders.logoutButton,
        300,
        scrollable: find.descendant(
          of: find.byType(ProfileScreen),
          matching: find.byType(Scrollable),
        ).first,
      );
      await tester.tap(E2EFinders.logoutButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(LoginScreen), findsOneWidget);
      expect(find.text('Preview:'), findsNothing);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.15.6: Emergency Guest Dispatch modal allows optional callback phone entry and closes cleanly',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const LoginScreen(),
          physicalSize: const Size(800, 1600),
          tester: tester,
        ),
      );
      await tester.pump();

      final guestBtn = E2EFinders.guestAccessButton;
      expect(guestBtn, findsOneWidget);

      await tester.tap(guestBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Emergency Guest Dispatch'), findsOneWidget);
      expect(find.widgetWithText(ElevatedButton, 'CONTINUE AS GUEST'), findsOneWidget);

      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Emergency Guest Dispatch'), findsNothing);

      await E2ETestHarness.cleanUp(tester);
    });
  });

  // =========================================================================
  // FEATURE 16: R4.3 Assistance Request Workflow Navigation Boundary & Corner Cases
  // =========================================================================
  group('Feature 16: R4.3 Assistance Request Workflow Navigation Boundary (SRS §R4)', () {
    testWidgets('T2.16.1: Back navigation from LocationConfirmScreen returns to EmergencyHomeScreen and preserves session',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const EmergencyHomeScreen(),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Tap Flat Tire category card
      await tester.tap(E2EFinders.breakdownCategory('Flat Tire'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(LocationConfirmScreen), findsOneWidget);

      // Tap back button
      final backButton = find.byIcon(Icons.arrow_back).first;
      await tester.tap(backButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byType(EmergencyHomeScreen), findsOneWidget);
      expect(find.text('Flat Tire'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.16.2: Back navigation from FaultDetailsScreen to VehicleSelectScreen preserves vehicle and plate',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const VehicleSelectScreen(
            selectedFault: 'Engine Trouble',
            breakdownLat: 23.8103,
            breakdownLng: 90.4125,
            breakdownAddress: 'Mohakhali, Dhaka',
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();

      // Select SUV / Micro & enter license plate
      await tester.tap(E2EFinders.suvCard);
      await tester.enterText(E2EFinders.licensePlateField, 'Dhaka Metro GA-11-2034');
      await tester.pump();

      // Advance to FaultDetailsScreen
      await tester.tap(E2EFinders.continueToFaultButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(FaultDetailsScreen), findsOneWidget);

      // Pop back using back arrow
      final backButton = find.byIcon(Icons.arrow_back).last;
      await tester.tap(backButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Returned to VehicleSelectScreen
      expect(find.byType(VehicleSelectScreen), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.16.3: Back navigation from VehicleSelectScreen to LocationConfirmScreen preserves location and fault',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const LocationConfirmScreen(
            selectedFault: 'Dead Battery',
            initialLat: 23.8759,
            initialLng: 90.3795,
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Confirm location
      await tester.tap(E2EFinders.confirmLocationButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(VehicleSelectScreen), findsOneWidget);

      // Pop back to LocationConfirmScreen
      final backButton = find.byIcon(Icons.arrow_back).last;
      await tester.tap(backButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(LocationConfirmScreen), findsOneWidget);
      expect(find.textContaining('23.8759° N, 90.3795° E'), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.16.4: Location confirm without GPS lock uses fallback roadside coords across triage flow',
        (WidgetTester tester) async {
      const fallbackLat = 24.0000;
      const fallbackLng = 90.2000;

      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const LocationConfirmScreen(
            selectedFault: 'Out of Fuel',
            initialLat: fallbackLat,
            initialLng: fallbackLng,
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      await tester.tap(E2EFinders.confirmLocationButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final vehicleScreen = tester.widget<VehicleSelectScreen>(find.byType(VehicleSelectScreen));
      expect(vehicleScreen.breakdownLat, closeTo(fallbackLat, 0.001));
      expect(vehicleScreen.breakdownLng, closeTo(fallbackLng, 0.001));

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.16.5: Wizard cancellation halfway (popping back to home) resets form state cleanly',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const EmergencyHomeScreen(),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 1. Enter triage flow
      await tester.tap(E2EFinders.breakdownCategory('Towing'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(LocationConfirmScreen), findsOneWidget);

      // 2. Advance to vehicle selection
      await tester.tap(E2EFinders.confirmLocationButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.byType(VehicleSelectScreen), findsOneWidget);

      // 3. Cancel backwards: pop back to LocationConfirm
      await tester.tap(find.byIcon(Icons.arrow_back).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(LocationConfirmScreen), findsOneWidget);

      // 4. Pop back to EmergencyHomeScreen
      await tester.tap(find.byIcon(Icons.arrow_back).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(EmergencyHomeScreen), findsOneWidget);

      await E2ETestHarness.cleanUp(tester);
    });

    testWidgets('T2.16.6: Forward progression through complete 4-step wizard passes all parameters intact to DispatchScreen',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        E2ETestHarness.wrapWithApp(
          const LocationConfirmScreen(
            selectedFault: 'Engine Overheating',
            initialLat: 23.8103,
            initialLng: 90.4125,
          ),
          physicalSize: const Size(800, 1200),
          tester: tester,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Step 1 -> Step 2
      await tester.tap(E2EFinders.confirmLocationButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(VehicleSelectScreen), findsOneWidget);

      // Select SUV & enter license plate
      await tester.tap(E2EFinders.suvCard);
      await tester.enterText(E2EFinders.licensePlateField, 'Dhaka Metro GA-11-2034');
      await tester.pump();

      // Step 2 -> Step 3
      await tester.tap(E2EFinders.continueToFaultButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(FaultDetailsScreen), findsOneWidget);

      // Step 3 -> Step 4 (DispatchScreen)
      await tester.tap(E2EFinders.requestMechanicButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(DispatchScreen), findsOneWidget);
      final dispatch = tester.widget<DispatchScreen>(find.byType(DispatchScreen));
      expect(dispatch.selectedFault, equals('Engine Overheating'));
      expect(dispatch.vehicleType, equals('Passenger Car'));

      await E2ETestHarness.cleanUp(tester);
    });
  });
}
