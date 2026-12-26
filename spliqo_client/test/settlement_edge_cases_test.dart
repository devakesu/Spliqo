import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/data/repositories/payment_repository.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/state/session_providers.dart';

class _TestEdgePaymentRepository implements PaymentRepository {
  new();

  String? confirmedParticipantId;
  String? confirmedAction;
  PayPreference? lastPreference;
  bool markedPending = false;
  Completer<void>? updatePreferenceCompleter;

  @override
  Future<PaymentIntentModel> getPaymentIntent(String sessionId) async {
    return const PaymentIntentModel(
      payoutMethodType: PayoutMethodType.upiId,
      payoutMethodValue: 'host@okaxis',
      amountPaise: 30000,
      formattedAmount: '300.00',
      payeeName: 'Host Alice',
      referenceCode: 'SPL-SESSIO',
    );
  }

  @override
  Future<PayoutProfileModel> getPayoutProfile() async =>
      const PayoutProfileModel(
        phoneNumber: '+919876543210',
        upiIds: ['host@okaxis'],
      );

  @override
  Future<SettlementModel> updatePaymentPreference({
    required String sessionId,
    required PayPreference preference,
  }) async {
    lastPreference = preference;
    if (updatePreferenceCompleter != null) {
      await updatePreferenceCompleter!.future;
    }
    return SettlementModel(
      participantId: 'part-guest',
      sessionId: sessionId,
      finalAmountPaise: 30000,
      payPreference: preference,
      payStatus: PayStatus.unpaid,
    );
  }

  @override
  Future<SettlementModel> markPaymentPending(
    String sessionId, {
    String? idempotencyKey,
  }) async {
    markedPending = true;
    return const SettlementModel(
      participantId: 'part-guest',
      sessionId: 'session-edge-1',
      finalAmountPaise: 30000,
      payPreference: PayPreference.payToHost,
      payStatus: PayStatus.pending,
    );
  }

  @override
  Future<SettlementModel> confirmPayment({
    required String sessionId,
    required String targetParticipantId,
    required String action,
    String? idempotencyKey,
  }) async {
    confirmedParticipantId = targetParticipantId;
    confirmedAction = action;
    return SettlementModel(
      participantId: targetParticipantId,
      sessionId: sessionId,
      finalAmountPaise: 30000,
      payPreference: PayPreference.payToHost,
      payStatus: action == 'confirm_paid' ? PayStatus.paid : PayStatus.unpaid,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestAssistService extends PaymentAssistService {
  new() : super(secureStorage: SecureStorageService());

  final List<String> cancelledSessions = [];
  final List<Map<String, String>> postedNotifications = [];

  @override
  Future<List<InstalledUpiApp>> getInstalledUpiApps() async => const [
    InstalledUpiApp(id: 'com.google.android.apps.nbu.paisa.user', name: 'GPay'),
  ];

  @override
  Future<bool> showPaymentNotification({
    required String sessionId,
    required String headerLabel,
    required String formattedAmount,
    required String subtitle,
  }) async {
    postedNotifications.add({
      'sessionId': sessionId,
      'headerLabel': headerLabel,
      'formattedAmount': formattedAmount,
      'subtitle': subtitle,
    });
    return true;
  }

  @override
  Future<void> cancelForSession(String sessionId) async {
    cancelledSessions.add(sessionId);
  }
}

class _TestSettlementRoomNotifier extends SessionRoomNotifier {
  new(super.sessionId, this.initialState, {this.onRefresh});

  final SessionRoomState initialState;
  final SessionRoomState Function(SessionRoomState current)? onRefresh;

  @override
  SessionRoomState build() => initialState;

  @override
  Future<void> refresh() async {
    if (onRefresh != null) {
      state = onRefresh!(state);
    }
  }

  SessionRoomState get currentState => state;
  set currentState(SessionRoomState next) {
    state = next;
  }
}

void main() {
  const sessionId = 'session-edge-1';

  const hostParticipant = ParticipantModel(
    id: 'part-host',
    sessionId: sessionId,
    userId: 'user-host',
    displayName: 'Host Alice',
    role: ParticipantRole.host,
  );

  const guestParticipant = ParticipantModel(
    id: 'part-guest',
    sessionId: sessionId,
    userId: 'user-guest',
    displayName: 'Guest Bob',
    role: ParticipantRole.participant,
  );

  const otherGuestParticipant = ParticipantModel(
    id: 'part-other',
    sessionId: sessionId,
    userId: 'user-other',
    displayName: 'Guest Charlie',
    role: ParticipantRole.participant,
  );

  const sampleSession = SessionModel(
    id: sessionId,
    hostId: 'user-host',
    title: 'Weekend Lunch',
    currency: 'INR',
    subtotalPaise: 60000,
    taxPaise: 0,
    serviceChargePaise: 0,
    discountPaise: 0,
    roundOffPaise: 0,
    totalPaise: 60000,
    status: SessionStatus.finalized,
    revision: 1,
  );

  group('Settlement Screen Edge Cases & Host Actions', () {
    testWidgets(
      'guest sees host as Paid Restaurant and never sees other guests settlement data (RLS regression)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        // Simulate RLS: guest receives ONLY their own settlement row.
        const rlsGuestState = SessionRoomState(
          session: sampleSession,
          participants: [
            hostParticipant,
            guestParticipant,
            otherGuestParticipant,
          ],
          settlements: [
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 25000,
              payPreference: PayPreference.undecided,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: 'part-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(
                _TestEdgePaymentRepository(),
              ),
              paymentAssistServiceProvider.overrideWithValue(
                _TestAssistService(),
              ),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(sessionId, rlsGuestState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const SettlementScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Table Participants'), findsOneWidget);
        expect(find.text('Paid Restaurant'), findsOneWidget);
        expect(find.text('₹0.00'), findsNothing);
        expect(find.text('UNPAID'), findsNothing);
        expect(find.text('Pay to Host'), findsOneWidget);
        expect(find.text('Pay Directly to Restaurant'), findsOneWidget);
        expect(find.text('Pay to Host Later'), findsOneWidget);
      },
    );

    testWidgets('guest saves Pay to Host Later with confirmation dialog', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = _TestEdgePaymentRepository();
      const guestUnpaidState = SessionRoomState(
        session: sampleSession,
        participants: [hostParticipant, guestParticipant],
        settlements: [
          SettlementModel(
            participantId: 'part-guest',
            sessionId: sessionId,
            finalAmountPaise: 30000,
            payPreference: PayPreference.undecided,
            payStatus: PayStatus.unpaid,
          ),
        ],
        currentParticipantId: 'part-guest',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            paymentRepositoryProvider.overrideWithValue(fakeRepo),
            paymentAssistServiceProvider.overrideWithValue(
              _TestAssistService(),
            ),
            sessionRoomProvider(sessionId).overrideWith(
              () => _TestSettlementRoomNotifier(sessionId, guestUnpaidState),
            ),
          ],
          child: const MaterialApp(
            home: SettlementScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pay to Host Later'));
      await tester.pumpAndSettle();
      expect(find.text('Pay Host Alice later?'), findsOneWidget);

      await tester.tap(find.text('Save for Later'));
      await tester.pumpAndSettle();
      expect(fakeRepo.lastPreference, PayPreference.payLater);
    });

    testWidgets('host rejects pending payment with confirmation dialog', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = _TestEdgePaymentRepository();
      const pendingState = SessionRoomState(
        session: sampleSession,
        participants: [hostParticipant, guestParticipant],
        settlements: [
          SettlementModel(
            participantId: 'part-host',
            sessionId: sessionId,
            finalAmountPaise: 30000,
            payPreference: PayPreference.payToHost,
            payStatus: PayStatus.paid,
          ),
          SettlementModel(
            participantId: 'part-guest',
            sessionId: sessionId,
            finalAmountPaise: 30000,
            payPreference: PayPreference.payRestaurant,
            payStatus: PayStatus.pending,
          ),
        ],
        currentParticipantId: 'part-host',
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            paymentRepositoryProvider.overrideWithValue(fakeRepo),
            sessionRoomProvider(sessionId).overrideWith(
              () => _TestSettlementRoomNotifier(sessionId, pendingState),
            ),
          ],
          child: const MaterialApp(
            home: SettlementScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Claimed direct restaurant payment'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'Reject'), findsOneWidget);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Reject'));
      await tester.pumpAndSettle();

      expect(find.text('Reject Payment?'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reject to Unpaid'));
      await tester.pumpAndSettle();

      expect(fakeRepo.confirmedParticipantId, 'part-guest');
      expect(fakeRepo.confirmedAction, 'reject_unpaid');
    });

    testWidgets(
      'renders celebratory banner when all participants are settled',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const allSettledState = SessionRoomState(
          session: sampleSession,
          participants: [hostParticipant, guestParticipant],
          settlements: [
            SettlementModel(
              participantId: 'part-host',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.paid,
            ),
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.paid,
            ),
          ],
          currentParticipantId: 'part-host',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(
                _TestEdgePaymentRepository(),
              ),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(sessionId, allSettledState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const SettlementScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('All Shares Settled'), findsOneWidget);
        expect(find.text('Export & Share Breakdown'), findsOneWidget);
      },
    );

    testWidgets('participant opens Pay to Host sheet with host UPI ID', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const guestUnpaidState = SessionRoomState(
        session: sampleSession,
        participants: [hostParticipant, guestParticipant],
        settlements: [
          SettlementModel(
            participantId: 'part-guest',
            sessionId: sessionId,
            finalAmountPaise: 30000,
            payPreference: PayPreference.payToHost,
            payStatus: PayStatus.unpaid,
          ),
        ],
        currentParticipantId: 'part-guest',
      );

      final assistService = _TestAssistService();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            paymentRepositoryProvider.overrideWithValue(
              _TestEdgePaymentRepository(),
            ),
            paymentAssistServiceProvider.overrideWithValue(assistService),
            sessionRoomProvider(sessionId).overrideWith(
              () => _TestSettlementRoomNotifier(sessionId, guestUnpaidState),
            ),
          ],
          child: const MaterialApp(
            home: SettlementScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Pay to Host'));
      await tester.pumpAndSettle();

      expect(find.text('Pay to Host Alice'), findsOneWidget);
      expect(find.text('host@okaxis'), findsOneWidget);
      expect(find.text('9876543210'), findsNothing);
      expect(find.text('GPay'), findsOneWidget);
      // Notification starts immediately upon selecting Pay to Host (without raw UPI ID).
      expect(assistService.postedNotifications, hasLength(1));
      final notif = assistService.postedNotifications.single;
      expect(notif['formattedAmount'], equals('₹300.00'));
      expect(notif['headerLabel'], contains('PAY TO Host Alice'));
      expect(notif.values.join(' '), isNot(contains('host@okaxis')));
    });

    testWidgets(
      'participant starts payment notification immediately on Pay Directly to Restaurant',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const guestUnpaidState = SessionRoomState(
          session: sampleSession,
          participants: [hostParticipant, guestParticipant],
          settlements: [
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.undecided,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: 'part-guest',
        );

        final assistService = _TestAssistService();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(
                _TestEdgePaymentRepository(),
              ),
              paymentAssistServiceProvider.overrideWithValue(assistService),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(sessionId, guestUnpaidState),
              ),
            ],
            child: const MaterialApp(
              home: SettlementScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Pay Directly to Restaurant'));
        await tester.pumpAndSettle();

        expect(find.text('Pay Restaurant Directly'), findsOneWidget);
        expect(assistService.postedNotifications, hasLength(1));
        final notif = assistService.postedNotifications.single;
        expect(notif['formattedAmount'], equals('₹300.00'));
        expect(notif['headerLabel'], contains('PAY RESTAURANT'));
      },
    );

    testWidgets(
      'host opens redesigned Mark as Paid dialog with Confirm Payment and views participant items',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = _TestEdgePaymentRepository();
        const sessionWithItems = SessionModel(
          id: sessionId,
          hostId: 'user-host',
          title: 'Weekend Lunch',
          currency: 'INR',
          subtotalPaise: 50000,
          taxPaise: 10000,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 60000,
          status: SessionStatus.finalized,
          revision: 1,
          items: [
            BillItemModel(
              id: 'item-1',
              sessionId: sessionId,
              position: 0,
              name: 'Masala Dosa',
              pricePaise: 25000,
            ),
            BillItemModel(
              id: 'item-2',
              sessionId: sessionId,
              position: 1,
              name: 'Filter Coffee',
              pricePaise: 25000,
            ),
          ],
        );

        const hostUnpaidState = SessionRoomState(
          session: sessionWithItems,
          participants: [hostParticipant, guestParticipant],
          claims: [
            ClaimModel(
              id: 'c-1',
              sessionId: sessionId,
              itemId: 'item-1',
              participantId: 'part-host',
              source: ClaimSource.self,
            ),
            ClaimModel(
              id: 'c-2',
              sessionId: sessionId,
              itemId: 'item-2',
              participantId: 'part-guest',
              source: ClaimSource.self,
            ),
          ],
          settlements: [
            SettlementModel(
              participantId: 'part-host',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.paid,
            ),
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: 'part-host',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(fakeRepo),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(sessionId, hostUnpaidState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const SettlementScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Compact inline Mark Paid button (no extra offline transfer row)
        expect(find.text('Cash or offline transfer?'), findsNothing);
        await tester.tap(find.text('Mark Paid').first);
        await tester.pumpAndSettle();

        // Redesigned dialog with bold amount, name, and Confirm Payment icon button
        expect(find.text('Mark as Paid?'), findsOneWidget);
        expect(find.text('Confirm Payment'), findsOneWidget);
        expect(find.text('₹300.00'), findsWidgets);
        await tester.tap(find.text('Confirm Payment'));
        await tester.pumpAndSettle();
        expect(fakeRepo.confirmedAction, 'confirm_paid');

        // Tap Guest Bob card to view claimed items in shared sheet (Final Share mode)
        await tester.tap(find.text('Guest Bob'));
        await tester.pumpAndSettle();

        expect(find.text('1 item claimed'), findsOneWidget);
        expect(find.text('Filter Coffee'), findsOneWidget);
        expect(find.text('Final Share'), findsOneWidget);
        expect(find.text('Tax, Adj. & Rounding'), findsOneWidget);
      },
    );

    testWidgets(
      'guest tapping host sees claimed items without leaking final share summary',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const sessionWithItems = SessionModel(
          id: sessionId,
          hostId: 'user-host',
          title: 'Weekend Lunch',
          currency: 'INR',
          subtotalPaise: 50000,
          taxPaise: 10000,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 60000,
          status: SessionStatus.finalized,
          revision: 1,
          items: [
            BillItemModel(
              id: 'item-1',
              sessionId: sessionId,
              position: 0,
              name: 'Masala Dosa',
              pricePaise: 25000,
            ),
          ],
        );

        const guestState = SessionRoomState(
          session: sessionWithItems,
          participants: [hostParticipant, guestParticipant],
          claims: [
            ClaimModel(
              id: 'c-1',
              sessionId: sessionId,
              itemId: 'item-1',
              participantId: 'part-host',
              source: ClaimSource.self,
            ),
          ],
          settlements: [
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.undecided,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: 'part-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(
                _TestEdgePaymentRepository(),
              ),
              paymentAssistServiceProvider.overrideWithValue(
                _TestAssistService(),
              ),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(sessionId, guestState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const SettlementScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Host Alice'));
        await tester.tap(find.text('Host Alice'));
        await tester.pumpAndSettle();

        expect(find.text('Masala Dosa'), findsOneWidget);
        expect(find.text('Final Share'), findsNothing);
      },
    );

    testWidgets(
      'guest confirming Pay Later redirects back to Home with confirmation message',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = _TestEdgePaymentRepository();
        const guestState = SessionRoomState(
          session: sampleSession,
          participants: [hostParticipant, guestParticipant],
          settlements: [
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.undecided,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: 'part-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(fakeRepo),
              paymentAssistServiceProvider.overrideWithValue(
                _TestAssistService(),
              ),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(sessionId, guestState),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              const SettlementScreen(sessionId: sessionId),
                        ),
                      ),
                      child: const Text('Home Marker'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Home Marker'));
        await tester.pumpAndSettle();
        expect(find.byType(SettlementScreen), findsOneWidget);

        await tester.tap(find.text('Pay to Host Later'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Save for Later'));
        await tester.pumpAndSettle();

        expect(fakeRepo.lastPreference, PayPreference.payLater);
        expect(find.text('Home Marker'), findsOneWidget);
        expect(find.byType(SettlementScreen), findsNothing);
        expect(find.text('Saved as Pay Later.'), findsOneWidget);
      },
    );

    testWidgets(
      'host confirming payment stays on settlement screen and surfaces Pay Later participants first',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        const secondGuest = ParticipantModel(
          id: 'part-guest-2',
          sessionId: sessionId,
          userId: 'u-guest-2',
          role: ParticipantRole.participant,
          displayName: 'Guest Carol',
        );

        final fakeRepo = _TestEdgePaymentRepository();
        const hostState = SessionRoomState(
          session: sampleSession,
          participants: [hostParticipant, guestParticipant, secondGuest],
          settlements: [
            SettlementModel(
              participantId: 'part-host',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.paid,
            ),
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.unpaid,
            ),
            // Carol already marked Pay Later — excluded from remaining settled check.
            SettlementModel(
              participantId: 'part-guest-2',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payLater,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: 'part-host',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(fakeRepo),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(
                  sessionId,
                  hostState,
                  onRefresh: (current) => current.copyWith(
                    settlements: const [
                      SettlementModel(
                        participantId: 'part-host',
                        sessionId: sessionId,
                        finalAmountPaise: 30000,
                        payPreference: PayPreference.payToHost,
                        payStatus: PayStatus.paid,
                      ),
                      SettlementModel(
                        participantId: 'part-guest',
                        sessionId: sessionId,
                        finalAmountPaise: 30000,
                        payPreference: PayPreference.payToHost,
                        payStatus: PayStatus.paid,
                      ),
                      SettlementModel(
                        participantId: 'part-guest-2',
                        sessionId: sessionId,
                        finalAmountPaise: 30000,
                        payPreference: PayPreference.payLater,
                        payStatus: PayStatus.unpaid,
                      ),
                    ],
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              const SettlementScreen(sessionId: sessionId),
                        ),
                      ),
                      child: const Text('Home Marker'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Home Marker'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('Mark Paid').last);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Confirm Payment'));
        await tester.pumpAndSettle();

        expect(fakeRepo.confirmedAction, 'confirm_paid');
        expect(fakeRepo.confirmedParticipantId, 'part-guest');
        expect(find.byType(SettlementScreen), findsOneWidget);
        expect(find.text('Payment confirmed.'), findsOneWidget);
        // Pay Later participant (Guest Carol) is surfaced first for the host.
        final carolY = tester.getTopLeft(find.text('Guest Carol')).dy;
        final bobY = tester.getTopLeft(find.text('Guest Bob')).dy;
        final aliceY = tester.getTopLeft(find.text('Host Alice (You)')).dy;
        expect(carolY, lessThan(bobY));
        expect(bobY, lessThan(aliceY));
        expect(find.textContaining('1 pay later'), findsOneWidget);
      },
    );

    testWidgets(
      'host stays on settlement screen when guest chooses Pay Later and sees Pay Later first',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final notifier = _TestSettlementRoomNotifier(
          sessionId,
          const SessionRoomState(
            session: sampleSession,
            participants: [hostParticipant, guestParticipant],
            settlements: [
              SettlementModel(
                participantId: 'part-host',
                sessionId: sessionId,
                finalAmountPaise: 30000,
                payPreference: PayPreference.payToHost,
                payStatus: PayStatus.paid,
              ),
              SettlementModel(
                participantId: 'part-guest',
                sessionId: sessionId,
                finalAmountPaise: 30000,
                payPreference: PayPreference.undecided,
                payStatus: PayStatus.unpaid,
              ),
            ],
            currentParticipantId: 'part-host',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(
                _TestEdgePaymentRepository(),
              ),
              sessionRoomProvider(sessionId).overrideWith(() => notifier),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).push(
                        MaterialPageRoute<void>(
                          builder: (_) =>
                              const SettlementScreen(sessionId: sessionId),
                        ),
                      ),
                      child: const Text('Home Marker'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Home Marker'));
        await tester.pumpAndSettle();
        expect(find.byType(SettlementScreen), findsOneWidget);

        notifier.currentState = notifier.state.copyWith(
          settlements: const [
            SettlementModel(
              participantId: 'part-host',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payToHost,
              payStatus: PayStatus.paid,
            ),
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.payLater,
              payStatus: PayStatus.unpaid,
            ),
          ],
        );
        await tester.pumpAndSettle();

        expect(find.byType(SettlementScreen), findsOneWidget);
        expect(find.textContaining('1 pay later'), findsOneWidget);
        expect(find.text('Pay Later'), findsWidgets);
        final bobY = tester.getTopLeft(find.text('Guest Bob')).dy;
        final aliceY = tester.getTopLeft(find.text('Host Alice (You)')).dy;
        expect(bobY, lessThan(aliceY));
      },
    );

    testWidgets(
      'shows immediate loading state while Pay to Host request is in flight',
      (tester) async {
        final fakeRepo = _TestEdgePaymentRepository()
          ..updatePreferenceCompleter = Completer<void>();

        const state = SessionRoomState(
          session: sampleSession,
          participants: [hostParticipant, guestParticipant],
          settlements: [
            SettlementModel(
              participantId: 'part-guest',
              sessionId: sessionId,
              finalAmountPaise: 30000,
              payPreference: PayPreference.undecided,
              payStatus: PayStatus.unpaid,
            ),
          ],
          currentParticipantId: 'part-guest',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentRepositoryProvider.overrideWithValue(fakeRepo),
              paymentAssistServiceProvider.overrideWithValue(
                _TestAssistService(),
              ),
              sessionRoomProvider(sessionId).overrideWith(
                () => _TestSettlementRoomNotifier(sessionId, state),
              ),
            ],
            child: const MaterialApp(
              home: SettlementScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Pay to Host'));
        await tester.pump();
        expect(find.text('Opening payment…'), findsOneWidget);

        fakeRepo.updatePreferenceCompleter!.complete();
        await tester.pumpAndSettle();
        expect(find.text('Pay to Host Alice'), findsOneWidget);
      },
    );
  });
}
