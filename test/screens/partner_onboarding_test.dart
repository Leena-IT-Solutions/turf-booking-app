import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mocktail/mocktail.dart';
import 'package:turf_booking/core/api_client.dart';
import 'package:turf_booking/screens/auth_screen.dart';
import 'package:turf_booking/screens/main/home_tab.dart';
import 'package:turf_booking/screens/partner/partner_turfs_screen.dart';

class MockHttpClient extends Mock implements http.Client {}

void main() {
  late MockHttpClient mockClient;

  setUpAll(() {
    registerFallbackValue(Uri());
  });

  setUp(() {
    mockClient = MockHttpClient();
    ApiClient.client = mockClient;
  });

  tearDown(() {
    ApiClient.client = http.Client();
  });

  group('Partner Onboarding UI Tests', () {
    testWidgets('HomeTab shows Onboard Your Turf Now banner for Turf Owners with 0 turfs', (tester) async {
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeTab(
              userName: 'Vikram',
              sliderLoading: false,
              sliderImages: const [],
              sliderPageController: null,
              sliderCurrentPage: 0,
              isLocating: false,
              selectedCity: 'Pune',
              turfsLoading: false,
              filteredTurfs: const [],
              selectedLatitude: null,
              selectedLongitude: null,
              calculateDistance: (_, _, _, _) => 0,
              onSliderPageChanged: (_) {},
              onOpenCityPicker: () {},
              onRefreshTurfs: () async {},
              onOpenTurfDetail: (_) {},
              isTurfOwner: true,
              partnerSummary: const {
                'is_partner': true,
                'turfs_count': 0,
                'needs_onboarding': true,
              },
              onOpenPartnerOnboarding: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Onboard Your Turf Now'), findsOneWidget);
      expect(find.text('Onboard Turf →'), findsOneWidget);

      await tester.tap(find.text('Onboard Turf →'));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('HomeTab hides partner onboarding banner for regular players', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeTab(
              userName: 'Player One',
              sliderLoading: false,
              sliderImages: const [],
              sliderPageController: null,
              sliderCurrentPage: 0,
              isLocating: false,
              selectedCity: 'Mumbai',
              turfsLoading: false,
              filteredTurfs: const [],
              selectedLatitude: null,
              selectedLongitude: null,
              calculateDistance: (_, _, _, _) => 0,
              onSliderPageChanged: (_) {},
              onOpenCityPicker: () {},
              onRefreshTurfs: () async {},
              onOpenTurfDetail: (_) {},
              isTurfOwner: false,
            ),
          ),
        ),
      );

      expect(find.text('Onboard Your Turf Now'), findsNothing);
    });

    testWidgets('PartnerTurfsScreen shows onboarding hero when partner has no turfs yet', (tester) async {
      when(() => mockClient.get(
            Uri.parse('${ApiClient.baseUrl}/partner/onboarding/catalog'),
            headers: any(named: 'headers'),
          )).thenAnswer((_) async => http.Response(
            jsonEncode({
              'surface_types': ['Synthetic', 'Mat'],
              'sports': [
                {'id': 1, 'name': 'Box Cricket'},
              ],
              'facilities': [],
              'equipments': [],
              'states': [
                {'code': '27', 'name': 'Maharashtra'},
              ],
              'partner_summary': {
                'is_partner': true,
                'on_trial': true,
                'trial_days_left': 30,
                'turfs_count': 0,
                'needs_onboarding': true,
              },
              'turfs': [],
            }),
            200,
          ));

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PartnerTurfsScreen(token: 'test-token'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Onboard Your Sports Turf & Go Live Today'), findsOneWidget);
      expect(find.text('Start Turf Onboarding Now'), findsOneWidget);
    });

    testWidgets('AuthScreen allows switching to WhatsApp OTP Login and Turf Owner Registration', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: AuthScreen(onLoginSuccess: (_, _) {}),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to passwordless WhatsApp OTP Login
      expect(find.text('Log In with WhatsApp OTP (No Password)'), findsOneWidget);
      await tester.tap(find.text('Log In with WhatsApp OTP (No Password)'));
      await tester.pumpAndSettle();
      expect(find.text('Sign In via WhatsApp OTP'), findsOneWidget);

      // Go back and tap Turf Partner registration link
      await tester.tap(find.text('Use Password Instead'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('🏟️ Own a Sports Turf? Register as Turf Partner →'));
      await tester.pumpAndSettle();
      expect(find.text('Register as Turf Partner'), findsOneWidget);
    });
  });
}
