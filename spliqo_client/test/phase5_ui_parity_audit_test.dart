import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/data/repositories/activity_repository.dart';
import 'package:spliqo/data/repositories/auth_repository.dart';
import 'package:spliqo/data/repositories/payment_repository.dart';
import 'package:spliqo/domain/models/activity_models.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/activity_screen.dart';
import 'package:spliqo/presentation/screens/home_screen.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/screens/join_screen.dart';
import 'package:spliqo/presentation/screens/profile_screen.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/upi_payment_sheet.dart';
import 'package:spliqo/state/activity_providers.dart';
import 'package:spliqo/state/activity_realtime.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';

import 'flow_test.dart';

class _EmptyActivityRepo extends ActivityRepository {
  new() : super(apiClient: ApiClient(baseUrl: 'http://unused'));

  @override
  Future<ActivityOverviewModel> fetchOverview() async =>
      const ActivityOverviewModel();

  @override
  Future<ActivityHistoryPageModel> fetchHistory({
    required ActivityFilterStatus status,
    required ActivityFilterCategory category,
    String? cursor,
    int limit = 25,
  }) async => const ActivityHistoryPageModel();
}

class _FakePaymentRepo extends PaymentRepository {
  new() : super(apiClient: ApiClient(baseUrl: 'http://unused'));

  @override
  Future<PayoutProfileModel> getPayoutProfile() async =>
      const PayoutProfileModel(upiIds: <String>[]);
}

class _FakeAuthNotifier extends AuthNotifier {
  @override
  AppAuthState build() => const AppAuthState(
    user: UserModel(
      id: 'host-u1',
      displayName: 'Host Alice',
      email: 'alice@example.com',
    ),
    authToken: 'tok-host',
  );
}

class _FakeAuthRepo extends Fake implements AuthRepository;

class _FakeAssist extends PaymentAssistService {
  new() : super(secureStorage: SecureStorageService());

  @override
  Future<List<InstalledUpiApp>> getInstalledUpiApps() async => const [];

  @override
  Future<void> cancelForSession(String sessionId) async {}
}

class _ReviewTestNotifier extends SessionRoomNotifier {
  new(super.sessionId, this._initial);

  final SessionRoomState _initial;

  @override
  SessionRoomState build() => _initial;
}

void main() {
  group('Phase 5 UI Alignment Parity & Accessibility', () {
    testWidgets(
      'Home, Activity, Profile, and HostReview share maxContentWidth=720 on wide viewport',
      (tester) async {
        tester.view.physicalSize = const Size(1200, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeSessionRepo = FakeSessionRepository();
        const reviewSession = SessionModel(
          id: 'rev-wide',
          hostId: 'host-u1',
          title: 'Big Team Dinner Celebration',
          currency: 'INR',
          subtotalPaise: 10000000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 10000000,
          status: SessionStatus.reviewing,
          revision: 1,
          items: [
            BillItemModel(
              id: 'i1',
              sessionId: 'rev-wide',
              position: 0,
              name: 'Platter',
              pricePaise: 10000000,
            ),
          ],
        );

        final screens = <String, Widget>{
          'HomeScreen': const HomeScreen(),
          'ActivityScreen': const ActivityScreen(),
          'ProfileScreen': const ProfileScreen(),
          'HostReviewScreen': const HostReviewScreen(sessionId: 'rev-wide'),
        };

        for (final entry in screens.entries) {
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                authNotifierProvider.overrideWith(_FakeAuthNotifier.new),
                authRepositoryProvider.overrideWithValue(_FakeAuthRepo()),
                sessionRepositoryProvider.overrideWithValue(fakeSessionRepo),
                activityRepositoryProvider.overrideWithValue(
                  _EmptyActivityRepo(),
                ),
                activityRealtimeEnabledProvider.overrideWithValue(false),
                paymentRepositoryProvider.overrideWithValue(_FakePaymentRepo()),
                sessionRoomProvider('rev-wide').overrideWith(
                  () => _ReviewTestNotifier(
                    'rev-wide',
                    const SessionRoomState(
                      session: reviewSession,
                      participants: [
                        ParticipantModel(
                          id: 'p-host',
                          sessionId: 'rev-wide',
                          userId: 'host-u1',
                          role: ParticipantRole.host,
                          displayName: 'Host Alice',
                        ),
                      ],
                      currentParticipantId: 'p-host',
                    ),
                  ),
                ),
              ],
              child: MaterialApp(theme: AppTheme.lightTheme, home: entry.value),
            ),
          );
          await tester.pumpAndSettle();

          final matchedConstraints = tester
              .widgetList<ConstrainedBox>(find.byType(ConstrainedBox))
              .any(
                (box) => box.constraints.maxWidth == AppLayout.maxContentWidth,
              );
          expect(
            matchedConstraints,
            isTrue,
            reason:
                '${entry.key} must apply AppLayout.maxContentWidth (${AppLayout.maxContentWidth})',
          );
        }
      },
    );

    testWidgets('JoinScreen uses shared SpliqoTabHeader', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [authNotifierProvider.overrideWith(_FakeAuthNotifier.new)],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const JoinScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SpliqoTabHeader), findsOneWidget);
    });

    testWidgets(
      'HostReviewScreen renders ₹1,00,000.00 without truncation or overflow at 360px and 1.6x text scale',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const session = SessionModel(
          id: 'rev-tight',
          hostId: 'host-u1',
          title: 'Very Long Restaurant Name For Accessibility Wrapping Check',
          currency: 'INR',
          subtotalPaise: 10000000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 10000000,
          status: SessionStatus.reviewing,
          revision: 1,
          items: [
            BillItemModel(
              id: 'i1',
              sessionId: 'rev-tight',
              position: 0,
              name: 'Grand Feast Platter',
              pricePaise: 10000000,
            ),
          ],
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider('rev-tight').overrideWith(
                () => _ReviewTestNotifier(
                  'rev-tight',
                  const SessionRoomState(
                    session: session,
                    participants: [
                      ParticipantModel(
                        id: 'p-host',
                        sessionId: 'rev-tight',
                        userId: 'host-u1',
                        role: ParticipantRole.host,
                        displayName: 'Host Alice',
                      ),
                    ],
                    currentParticipantId: 'p-host',
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.6)),
                child: child!,
              ),
              home: const HostReviewScreen(sessionId: 'rev-tight'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final amountTexts = tester.widgetList<Text>(find.text('₹1,00,000.00'));
        expect(amountTexts, isNotEmpty);
        for (final t in amountTexts) {
          expect(t.overflow, isNot(TextOverflow.ellipsis));
        }
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('SpliqoToast dismiss button meets 48x48dp tap target', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => SpliqoToast.info(context, 'Tap target test'),
                child: const Text('Show Toast'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Toast'));
      await tester.pump(const Duration(milliseconds: 300));

      final dismissButton = find.byTooltip('Dismiss');
      expect(dismissButton, findsOneWidget);
      final size = tester.getSize(dismissButton);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));

      // Cleanly dismiss before test ends so no overlay timers remain.
      await tester.tap(dismissButton);
      await tester.pumpAndSettle();
    });

    testWidgets(
      'UpiPaymentSheet never leaks raw exception details on unexpected failure',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentAssistServiceProvider.overrideWithValue(_FakeAssist()),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Scaffold(
                body: UpiPaymentSheet(
                  sessionId: 'sess-safe',
                  mode: UpiPaymentSheetMode.payToHost,
                  amountPaise: 42650,
                  referenceCode: 'SPL-123456',
                  payeeName: 'Alice Host',
                  intent: const PaymentIntentModel(
                    payoutMethodType: PayoutMethodType.upiId,
                    payoutMethodValue: 'host1@okaxis',
                    amountPaise: 42650,
                    formattedAmount: '426.50',
                    payeeName: 'Alice Host',
                    referenceCode: 'SPL-123456',
                  ),
                  onMarkPaid: () async {
                    throw Exception('secret_db_column_xyz');
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final cta = find.text("I've Paid Host · Notify Host");
        await tester.ensureVisible(cta);
        await tester.tap(cta);
        await tester.pumpAndSettle();

        final confirm = find.text('Notify Host');
        expect(confirm, findsOneWidget);
        await tester.tap(confirm);
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.textContaining('secret_db_column_xyz'), findsNothing);
        expect(
          find.textContaining('Could not notify host. Please try again.'),
          findsOneWidget,
        );
        final dismiss = find.byTooltip('Dismiss');
        if (dismiss.evaluate().isNotEmpty) {
          await tester.tap(dismiss);
          await tester.pumpAndSettle();
        }
      },
    );
  });
}
