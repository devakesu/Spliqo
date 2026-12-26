import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/data/repositories/payment_repository.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/presentation/screens/profile_screen.dart';
import 'package:spliqo/presentation/widgets/main_shell_scaffold.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'auth_test.dart';
import 'secure_storage_test.dart';

class _FakeProfileAuthRepository extends FakeAuthRepository {
  new({required super.supabase, required super.apiClient});

  String? lastSyncedDisplayName;

  @override
  Future<Map<String, dynamic>?> syncUserProfile({
    required String displayName,
    String? phoneNumber,
  }) async {
    lastSyncedDisplayName = displayName;
    return await super.syncUserProfile(
      displayName: displayName,
      phoneNumber: phoneNumber,
    );
  }
}

class _FakePaymentRepository extends PaymentRepository {
  new() : super(apiClient: ApiClient());

  PayoutProfileModel storedProfile = const PayoutProfileModel(upiIds: []);
  int saveCalls = 0;
  String? lastSavedPhone;
  List<String>? lastSavedUpis;

  @override
  Future<PayoutProfileModel> getPayoutProfile() async => storedProfile;

  @override
  Future<PayoutProfileModel> savePayoutProfile({
    required String phoneNumber,
    required List<String> upiIds,
    String? idempotencyKey,
  }) async {
    saveCalls++;
    lastSavedPhone = phoneNumber;
    lastSavedUpis = List<String>.from(upiIds);
    return storedProfile = PayoutProfileModel(
      phoneNumber: phoneNumber,
      maskedPhoneNumber:
          '+91••••••${phoneNumber.substring(phoneNumber.length - 4)}',
      upiIds: upiIds,
    );
  }
}

void main() {
  late FakeFlutterSecureStorage fakeStorage;
  late SecureStorageService secureStorageService;
  late _FakeProfileAuthRepository fakeAuthRepo;
  late _FakePaymentRepository fakePaymentRepo;

  setUp(() {
    fakeStorage = FakeFlutterSecureStorage();
    secureStorageService = SecureStorageService(storage: fakeStorage);
    fakeAuthRepo = _FakeProfileAuthRepository(
      supabase: SupabaseClient('https://placeholder.supabase.co', 'key'),
      apiClient: ApiClient(),
    );
    fakePaymentRepo = _FakePaymentRepository();
  });

  Widget buildTestApp({ThemeData? theme}) {
    return ProviderScope(
      overrides: [
        secureStorageServiceProvider.overrideWithValue(secureStorageService),
        authRepositoryProvider.overrideWithValue(fakeAuthRepo),
        paymentRepositoryProvider.overrideWithValue(fakePaymentRepo),
      ],
      child: MaterialApp(
        theme: theme ?? AppTheme.lightTheme,
        home: const ProfileScreen(),
      ),
    );
  }

  group('ProfileScreen UI, Backend & Guard Tests', () {
    testWidgets(
      'renders UPI Phone Number with +91, clarification text, top-right sign-out, and avatar edit sheet',
      (tester) async {
        await tester.pumpWidget(buildTestApp());
        await tester.pumpAndSettle();

        expect(find.text('Email Verified'), findsNothing);
        expect(find.text('Add Payment Mobile'), findsNothing);
        expect(
          find.text('Hardware-Encrypted Secure Storage Active'),
          findsNothing,
        );
        expect(find.byIcon(Icons.shield_rounded), findsNothing);

        expect(find.text('UPI Phone Number'), findsOneWidget);
        expect(find.text('+91'), findsOneWidget);
        expect(find.text(AppStrings.upiMobileClarification), findsOneWidget);
        expect(find.text('Add UPI ID'), findsOneWidget);
        expect(find.text(AppStrings.addMoreUpiCTA), findsOneWidget);

        final signOutFinder = find.byTooltip(AppStrings.signOutLabel);
        expect(signOutFinder, findsOneWidget);
        expect(
          find.descendant(of: find.byType(AppBar), matching: signOutFinder),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byType(AppBar),
            matching: find.byType(Image),
          ),
          findsOneWidget,
        );
        final signOutBox = tester.getSize(signOutFinder);
        expect(signOutBox.width, greaterThanOrEqualTo(48));
        expect(signOutBox.height, greaterThanOrEqualTo(48));

        await tester.tap(signOutFinder);
        await tester.pumpAndSettle();
        expect(find.text('Sign out of Spliqo?'), findsOneWidget);
        expect(fakeAuthRepo.signedOut, isFalse);

        await tester.tap(find.widgetWithText(OutlinedButton, 'Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Sign out of Spliqo?'), findsNothing);
        expect(fakeAuthRepo.signedOut, isFalse);

        await tester.tap(signOutFinder);
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(ElevatedButton, AppStrings.signOutLabel),
        );
        await tester.pumpAndSettle();
        expect(fakeAuthRepo.signedOut, isTrue);

        final editAvatarFinder = find.byTooltip('Edit profile picture');
        await tester.tap(editAvatarFinder);
        await tester.pumpAndSettle();
        expect(find.text('Replace profile picture'), findsOneWidget);
        expect(find.text('Remove profile picture'), findsOneWidget);
      },
    );

    testWidgets(
      'validates 10-digit phone and up to 5 UPI IDs, confirms changes in dialog, and saves to backend',
      (tester) async {
        await tester.pumpWidget(buildTestApp());
        await tester.pumpAndSettle();

        // Empty submit shows errors + colorful top error toast
        await tester.ensureVisible(find.text(AppStrings.saveUpiCTA));
        await tester.tap(find.text(AppStrings.saveUpiCTA));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(
          find.text('Enter your 10-digit UPI mobile number.'),
          findsOneWidget,
        );
        expect(find.text('UPI ID is required.'), findsOneWidget);
        expect(find.text('Please fix the highlighted fields.'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);

        // Pressing Save again while errors exist re-triggers top toast & shake
        await tester.ensureVisible(find.text(AppStrings.saveUpiCTA));
        await tester.tap(find.text(AppStrings.saveUpiCTA));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(find.text('Please fix the highlighted fields.'), findsOneWidget);
        await tester.pumpAndSettle();

        // Invalid short phone & invalid UPI
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(1), '98765');
        await tester.enterText(fields.at(2), 'invalid-upi');
        await tester.ensureVisible(find.text(AppStrings.saveUpiCTA));
        await tester.tap(find.text(AppStrings.saveUpiCTA));
        await tester.pumpAndSettle();

        expect(
          find.text('UPI Phone Number must be exactly 10 digits.'),
          findsOneWidget,
        );
        expect(
          find.text('Enter a valid UPI ID (e.g. name@okaxis).'),
          findsOneWidget,
        );

        // Enter valid phone & primary UPI ID, plus add up to 5
        await tester.enterText(fields.at(1), '9876543210');
        await tester.enterText(fields.at(2), 'Priya@okaxis');
        await tester.pumpAndSettle();

        for (var i = 2; i <= 5; i++) {
          await tester.ensureVisible(find.text(AppStrings.addMoreUpiCTA));
          await tester.tap(find.text(AppStrings.addMoreUpiCTA));
          await tester.pumpAndSettle();
          expect(find.text('UPI ID #$i'), findsOneWidget);
        }
        expect(find.text(AppStrings.addMoreUpiCTA), findsNothing);
        expect(find.text(AppStrings.maxUpiIdsReached), findsOneWidget);

        // Duplicate check
        final fiveFields = find.byType(TextFormField);
        await tester.enterText(fiveFields.at(3), 'priya@okaxis');
        await tester.enterText(fiveFields.at(4), 'second@oksbi');
        await tester.enterText(fiveFields.at(5), 'third@ybl');
        await tester.enterText(fiveFields.at(6), 'fourth@ibl');
        await tester.ensureVisible(find.text(AppStrings.saveUpiCTA));
        await tester.tap(find.text(AppStrings.saveUpiCTA));
        await tester.pumpAndSettle();
        expect(
          find.text('Duplicate UPI ID — enter a unique ID.'),
          findsNWidgets(2),
        );

        // Fix duplicate to unique ID
        await tester.enterText(fiveFields.at(3), 'first2@okaxis');
        await tester.ensureVisible(find.text(AppStrings.saveUpiCTA));
        await tester.tap(find.text(AppStrings.saveUpiCTA));
        await tester.pumpAndSettle();

        // Confirmation dialog appears with changes
        expect(find.text(AppStrings.confirmSaveTitle), findsOneWidget);
        expect(find.text('+91 9876543210'), findsOneWidget);
        expect(find.text('priya@okaxis'), findsAtLeastNWidgets(1));

        // Cancel does not persist
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(fakePaymentRepo.saveCalls, 0);

        // Confirm saves to backend and shows colorful top success toast
        await tester.ensureVisible(find.text(AppStrings.saveUpiCTA));
        await tester.tap(find.text(AppStrings.saveUpiCTA));
        await tester.pumpAndSettle();
        await tester.tap(find.text(AppStrings.confirmSaveCTA));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));

        expect(fakePaymentRepo.saveCalls, 1);
        expect(fakePaymentRepo.lastSavedPhone, '+919876543210');
        expect(fakePaymentRepo.lastSavedUpis, [
          'priya@okaxis',
          'first2@okaxis',
          'second@oksbi',
          'third@ybl',
          'fourth@ibl',
        ]);
        expect(find.text('Payout details saved securely.'), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'prompts to save on back press with unsaved changes and redirects Yes to confirmation dialog',
      (tester) async {
        fakePaymentRepo.storedProfile = const PayoutProfileModel(
          phoneNumber: '+919876543210',
          upiIds: ['priya@okaxis'],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              authRepositoryProvider.overrideWithValue(fakeAuthRepo),
              paymentRepositoryProvider.overrideWithValue(fakePaymentRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: ElevatedButton(
                    onPressed: () {
                      Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const ProfileScreen(),
                        ),
                      );
                    },
                    child: const Text('Open Profile'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Profile'));
        await tester.pumpAndSettle();

        // Pre-loaded values appear
        final phoneField = tester.widget<TextFormField>(
          find.byType(TextFormField).at(1),
        );
        expect(phoneField.controller?.text, '9876543210');
        expect(find.text('priya@okaxis'), findsOneWidget);

        // Modify phone number
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(1), '9988776655');
        await tester.pumpAndSettle();

        // Trigger back navigation
        await tester.pageBack();
        await tester.pumpAndSettle();

        // Unsaved changes prompt appears with Discard and Yes, save (no Cancel)
        expect(find.text(AppStrings.unsavedChangesTitle), findsOneWidget);
        expect(find.text(AppStrings.discardChangesCTA), findsOneWidget);
        expect(find.text(AppStrings.saveBeforeLeavingCTA), findsOneWidget);
        expect(find.text('Cancel'), findsNothing);

        // Press Yes -> redirects to Confirmation dialog showing changes
        await tester.tap(find.text(AppStrings.saveBeforeLeavingCTA));
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.confirmSaveTitle), findsOneWidget);
        expect(find.text('+91 9876543210 → +91 9988776655'), findsOneWidget);

        // Confirm & Save -> persists and completes back navigation
        await tester.tap(find.text(AppStrings.confirmSaveCTA));
        await tester.pumpAndSettle();

        expect(fakePaymentRepo.saveCalls, 1);
        expect(fakePaymentRepo.lastSavedPhone, '+919988776655');
        expect(find.text('Open Profile'), findsOneWidget);
      },
    );

    testWidgets(
      'prompts to save on tab change with unsaved changes and switches tab after confirmation',
      (tester) async {
        fakePaymentRepo.storedProfile = const PayoutProfileModel(
          phoneNumber: '+919876543210',
          upiIds: ['priya@okaxis'],
        );

        final router = GoRouter(
          initialLocation: '/profile',
          routes: [
            StatefulShellRoute.indexedStack(
              builder: (context, state, shell) =>
                  MainShellScaffold(navigationShell: shell),
              branches: [
                StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/home',
                      builder: (_, _) =>
                          const Scaffold(body: Center(child: Text('Home Tab'))),
                    ),
                  ],
                ),
                StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/activity',
                      builder: (_, _) => const Scaffold(
                        body: Center(child: Text('Activity Tab')),
                      ),
                    ),
                  ],
                ),
                StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/profile',
                      builder: (_, _) => const ProfileScreen(),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              authRepositoryProvider.overrideWithValue(fakeAuthRepo),
              paymentRepositoryProvider.overrideWithValue(fakePaymentRepo),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Edit primary UPI ID
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(2), 'priya_new@okaxis');
        await tester.pumpAndSettle();

        // Tap Home tab
        await tester.tap(find.text(AppStrings.navHome));
        await tester.pumpAndSettle();

        // Unsaved prompt appears
        expect(find.text(AppStrings.unsavedChangesTitle), findsOneWidget);

        // Press Yes -> redirects to Confirmation dialog
        await tester.tap(find.text(AppStrings.saveBeforeLeavingCTA));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.confirmSaveTitle), findsOneWidget);
        expect(find.text('priya@okaxis → priya_new@okaxis'), findsOneWidget);

        // Confirm -> saves and switches to Home tab
        await tester.tap(find.text(AppStrings.confirmSaveCTA));
        await tester.pumpAndSettle();

        expect(fakePaymentRepo.saveCalls, 1);
        expect(fakePaymentRepo.lastSavedUpis, ['priya_new@okaxis']);
        expect(find.text('Home Tab'), findsOneWidget);
      },
    );

    testWidgets(
      'clears validation errors when discarding unsaved changes on tab switch',
      (tester) async {
        fakePaymentRepo.storedProfile = const PayoutProfileModel(
          phoneNumber: '+919876543210',
          upiIds: ['priya@okaxis'],
        );

        final router = GoRouter(
          initialLocation: '/profile',
          routes: [
            StatefulShellRoute.indexedStack(
              builder: (context, state, shell) =>
                  MainShellScaffold(navigationShell: shell),
              branches: [
                StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/home',
                      builder: (_, _) =>
                          const Scaffold(body: Center(child: Text('Home Tab'))),
                    ),
                  ],
                ),
                StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/activity',
                      builder: (_, _) => const Scaffold(
                        body: Center(child: Text('Activity Tab')),
                      ),
                    ),
                  ],
                ),
                StatefulShellBranch(
                  routes: [
                    GoRoute(
                      path: '/profile',
                      builder: (_, _) => const ProfileScreen(),
                    ),
                  ],
                ),
              ],
            ),
          ],
        );
        addTearDown(router.dispose);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              authRepositoryProvider.overrideWithValue(fakeAuthRepo),
              paymentRepositoryProvider.overrideWithValue(fakePaymentRepo),
            ],
            child: MaterialApp.router(
              theme: AppTheme.lightTheme,
              routerConfig: router,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Enter invalid values and trigger validation errors
        final fields = find.byType(TextFormField);
        await tester.enterText(fields.at(1), '123');
        await tester.enterText(fields.at(2), 'bad-upi');
        await tester.ensureVisible(find.text(AppStrings.saveUpiCTA));
        await tester.tap(find.text(AppStrings.saveUpiCTA));
        await tester.pumpAndSettle();

        expect(
          find.text('UPI Phone Number must be exactly 10 digits.'),
          findsOneWidget,
        );
        expect(
          find.text('Enter a valid UPI ID (e.g. name@okaxis).'),
          findsOneWidget,
        );

        // Switch tab and discard changes
        await tester.tap(find.text(AppStrings.navHome));
        await tester.pumpAndSettle();
        await tester.tap(find.text(AppStrings.discardChangesCTA));
        await tester.pumpAndSettle();
        expect(find.text('Home Tab'), findsOneWidget);

        // Return to Profile tab: errors must be cleared and saved values restored
        await tester.tap(find.text(AppStrings.navProfile));
        await tester.pumpAndSettle();
        expect(
          find.text('UPI Phone Number must be exactly 10 digits.'),
          findsNothing,
        );
        expect(
          find.text('Enter a valid UPI ID (e.g. name@okaxis).'),
          findsNothing,
        );
        expect(find.text('priya@okaxis'), findsOneWidget);
      },
    );

    testWidgets(
      'validates and saves Username card to backend profile endpoint',
      (tester) async {
        await tester.pumpWidget(buildTestApp());
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.usernameCardTitle), findsOneWidget);
        expect(find.text(AppStrings.usernameLabel), findsNothing);
        expect(find.text(AppStrings.saveUsernameCTA), findsOneWidget);

        final usernameField = find.byType(TextFormField).at(0);
        await tester.enterText(usernameField, '   ');
        await tester.ensureVisible(find.text(AppStrings.saveUsernameCTA));
        await tester.tap(find.text(AppStrings.saveUsernameCTA));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));
        expect(find.text('Display name is required.'), findsOneWidget);
        expect(find.text('Please enter a valid username.'), findsOneWidget);
        await tester.tap(find.byTooltip('Dismiss'));
        await tester.pumpAndSettle();

        await tester.enterText(usernameField, 'Priya Sharma');
        await tester.ensureVisible(find.text(AppStrings.saveUsernameCTA));
        await tester.tap(find.text(AppStrings.saveUsernameCTA));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 260));

        expect(fakeAuthRepo.lastSyncedDisplayName, 'Priya Sharma');
        expect(find.text('Username updated.'), findsOneWidget);
        await tester.pumpAndSettle();
      },
    );

    testWidgets('renders cleanly in dark mode without layout exceptions', (
      tester,
    ) async {
      await tester.pumpWidget(buildTestApp(theme: AppTheme.darkTheme));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.profileTitle), findsOneWidget);
      expect(find.text(AppStrings.upiMobileLabel), findsOneWidget);
      expect(find.text(AppStrings.upiMobileClarification), findsOneWidget);
    });

    testWidgets(
      'does not show unsaved changes dialog on tab switch when UPI IDs are empty',
      (tester) async {
        for (final profile in const [
          PayoutProfileModel(phoneNumber: '+919876543210', upiIds: []),
          PayoutProfileModel(upiIds: []),
        ]) {
          fakePaymentRepo.storedProfile = profile;

          final router = GoRouter(
            initialLocation: '/profile',
            routes: [
              StatefulShellRoute.indexedStack(
                builder: (context, state, shell) =>
                    MainShellScaffold(navigationShell: shell),
                branches: [
                  StatefulShellBranch(
                    routes: [
                      GoRoute(
                        path: '/home',
                        builder: (_, _) => const Scaffold(
                          body: Center(child: Text('Home Tab')),
                        ),
                      ),
                    ],
                  ),
                  StatefulShellBranch(
                    routes: [
                      GoRoute(
                        path: '/activity',
                        builder: (_, _) => const Scaffold(
                          body: Center(child: Text('Activity Tab')),
                        ),
                      ),
                    ],
                  ),
                  StatefulShellBranch(
                    routes: [
                      GoRoute(
                        path: '/profile',
                        builder: (_, _) => const ProfileScreen(),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          );
          addTearDown(router.dispose);

          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                secureStorageServiceProvider.overrideWithValue(
                  secureStorageService,
                ),
                authRepositoryProvider.overrideWithValue(fakeAuthRepo),
                paymentRepositoryProvider.overrideWithValue(fakePaymentRepo),
              ],
              child: MaterialApp.router(
                theme: AppTheme.lightTheme,
                routerConfig: router,
              ),
            ),
          );
          await tester.pumpAndSettle();

          await tester.tap(find.text(AppStrings.navHome));
          await tester.pumpAndSettle();

          expect(find.text(AppStrings.unsavedChangesTitle), findsNothing);
          expect(find.text('Home Tab'), findsOneWidget);
        }
      },
    );
  });
}
