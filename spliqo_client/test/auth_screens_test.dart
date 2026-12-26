import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/router/app_router.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/presentation/screens/login_screen.dart';
import 'package:spliqo/presentation/screens/otp_verification_screen.dart';
import 'package:spliqo/presentation/screens/signup_screen.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_test.dart';
import 'secure_storage_test.dart';

void main() {
  late FakeFlutterSecureStorage fakeStorage;
  late SecureStorageService secureStorageService;
  late FakeAuthRepository fakeRepo;

  setUp(() {
    fakeStorage = FakeFlutterSecureStorage();
    secureStorageService = SecureStorageService(storage: fakeStorage);
    fakeRepo = FakeAuthRepository(
      supabase: SupabaseClient('https://placeholder.supabase.co', 'key'),
      apiClient: ApiClient(),
    );
  });

  group('Auth UI & Router Guard Tests', () {
    testWidgets(
      'LoginScreen renders Password/Email OTP modes and Google Sign-In',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              authRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: const MaterialApp(home: LoginScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.loginTitle), findsOneWidget);
        expect(find.text('Password'), findsNWidgets(2));
        expect(find.text('Email OTP'), findsOneWidget);
        expect(find.text('Phone OTP'), findsNothing);
        expect(find.text(AppStrings.continueWithGoogle), findsOneWidget);

        // Switch to Email OTP tab
        await tester.tap(find.text('Email OTP'));
        await tester.pumpAndSettle();
        expect(find.text('Send email code'), findsOneWidget);
      },
    );

    testWidgets(
      'LoginScreen renders cleanly in dark mode and respects reduce-motion',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              authRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: MaterialApp(
                theme: ThemeData.dark(useMaterial3: true),
                home: const LoginScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.loginTitle), findsOneWidget);
        expect(find.text(AppStrings.signInCTA), findsOneWidget);
        expect(find.text(AppStrings.forgotPassword), findsOneWidget);
        expect(find.bySemanticsLabel(AppStrings.appName), findsOneWidget);

        // Verify primary interactive controls meet 48dp minimum height.
        final googleSize = tester.getSize(
          find.ancestor(
            of: find.text(AppStrings.continueWithGoogle),
            matching: find.byType(InkWell),
          ),
        );
        expect(googleSize.height, greaterThanOrEqualTo(48));

        final signInSize = tester.getSize(
          find.ancestor(
            of: find.text(AppStrings.signInCTA),
            matching: find.byType(InkWell),
          ),
        );
        expect(signInSize.height, greaterThanOrEqualTo(48));

        // Opening and dismissing Forgot Password sheet must not dispose controller early.
        await tester.tap(find.text(AppStrings.forgotPassword));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.resetPasswordTitle), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.resetPasswordTitle), findsNothing);
      },
    );

    testWidgets(
      'LoginScreen renders cleanly in dark mode and respects reduce-motion',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              authRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MediaQuery(
              data: const MediaQueryData(disableAnimations: true),
              child: MaterialApp(
                theme: ThemeData.dark(useMaterial3: true),
                home: const LoginScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.loginTitle), findsOneWidget);
        expect(find.text(AppStrings.signInCTA), findsOneWidget);
        expect(find.text(AppStrings.forgotPassword), findsOneWidget);
        expect(find.bySemanticsLabel(AppStrings.appName), findsOneWidget);

        // Verify primary interactive controls meet 48dp minimum height.
        final googleSize = tester.getSize(
          find.ancestor(
            of: find.text(AppStrings.continueWithGoogle),
            matching: find.byType(InkWell),
          ),
        );
        expect(googleSize.height, greaterThanOrEqualTo(48));

        final signInSize = tester.getSize(
          find.ancestor(
            of: find.text(AppStrings.signInCTA),
            matching: find.byType(InkWell),
          ),
        );
        expect(signInSize.height, greaterThanOrEqualTo(48));

        // Opening and dismissing Forgot Password sheet must not dispose controller early.
        await tester.tap(find.text(AppStrings.forgotPassword));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.resetPasswordTitle), findsOneWidget);
        await tester.tapAt(const Offset(10, 10));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.resetPasswordTitle), findsNothing);
      },
    );

    testWidgets(
      'SignupScreen shows Google first, omits mobile/UPI, and shows 8+ char meter',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              authRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: const MaterialApp(home: SignupScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.signUpWithGoogle), findsOneWidget);
        expect(find.text('Display name'), findsOneWidget);
        expect(find.text('Email address'), findsOneWidget);
        expect(find.text('Password'), findsOneWidget);
        expect(find.text('Confirm password'), findsOneWidget);
        expect(find.text('8+ chars'), findsOneWidget);

        // Mobile & UPI removed from signup; Symbol chip removed.
        expect(find.text('Mobile number (India)'), findsNothing);
        expect(find.text('UPI ID (Optional)'), findsNothing);
        expect(find.text('10+ chars'), findsNothing);
        expect(find.text('Symbol'), findsNothing);

        // Google button appears above Display name field.
        final googleTop = tester
            .getTopLeft(find.text(AppStrings.signUpWithGoogle))
            .dy;
        final nameTop = tester.getTopLeft(find.text('Display name')).dy;
        expect(googleTop, lessThan(nameTop));
      },
    );

    testWidgets('Unauthenticated app launch routes from splash to login', (
      tester,
    ) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            authRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              final router = ref.watch(routerProvider);
              return MaterialApp.router(routerConfig: router);
            },
          ),
        ),
      );

      expect(find.text(AppStrings.appName), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.loginTitle), findsOneWidget);
      expect(find.text(AppStrings.startNewSplitCTA), findsNothing);
    });

    testWidgets(
      'OtpVerificationScreen uses on-screen keypad (no system keyboard), autofill, and paste',
      (tester) async {
        final container = ProviderContainer(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            authRepositoryProvider.overrideWithValue(fakeRepo),
          ],
        );
        addTearDown(container.dispose);

        final notifier = container.read(authNotifierProvider.notifier);
        await notifier.initAuth();
        await notifier.sendEmailLoginOtp(email: 'diner@spliqo.app');

        final testRouter = GoRouter(
          initialLocation: '/verify-otp',
          routes: [
            GoRoute(
              path: '/verify-otp',
              builder: (_, _) => const OtpVerificationScreen(),
            ),
            GoRoute(
              path: '/home',
              builder: (_, _) => const Scaffold(body: Text('Home')),
            ),
          ],
        );

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp.router(routerConfig: testRouter),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.pasteCodeCTA), findsOneWidget);
        expect(find.text('1'), findsOneWidget);
        expect(find.text('0'), findsOneWidget);

        final textField = tester.widget<TextField>(find.byType(TextField));
        expect(textField.keyboardType, equals(TextInputType.none));
        expect(textField.autofillHints, contains(AutofillHints.oneTimeCode));

        // Tap digits via the aesthetic on-screen keypad.
        for (final d in ['1', '2', '3', '4', '5']) {
          await tester.tap(find.text(d));
          await tester.pump();
        }
        expect(fakeRepo.lastOtpToken, isNull);

        await tester.tap(find.text('6'));
        await tester.pumpAndSettle();
        expect(fakeRepo.lastOtpToken, equals('123456'));
      },
    );

    testWidgets('Pressing Back on OtpVerificationScreen clears errorMessage', (
      tester,
    ) async {
      final container = ProviderContainer(
        overrides: [
          secureStorageServiceProvider.overrideWithValue(secureStorageService),
          authRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(authNotifierProvider.notifier);
      await notifier.initAuth();
      await notifier.sendEmailLoginOtp(email: 'diner@spliqo.app');

      // Simulate an invalid OTP error on the OTP screen.
      notifier.state = notifier.state.copyWith(
        errorMessage: 'Invalid verification code or code expired. Please retry or request a new code.',
      );

      final testRouter = GoRouter(
        initialLocation: '/login',
        routes: [
          GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
          GoRoute(
            path: '/verify-otp',
            builder: (_, _) => const OtpVerificationScreen(),
          ),
        ],
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(routerConfig: testRouter),
        ),
      );
      unawaited(testRouter.push('/verify-otp'));
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Invalid verification code or code expired. Please retry or request a new code.',
        ),
        findsOneWidget,
      );

      // Press BackButton -> error must NOT propagate back to LoginScreen.
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();

      expect(container.read(authNotifierProvider).errorMessage, isNull);
      expect(find.text(AppStrings.loginTitle), findsOneWidget);
      expect(
        find.text(
          'Invalid verification code or code expired. Please retry or request a new code.',
        ),
        findsNothing,
      );
    });
  });
}
