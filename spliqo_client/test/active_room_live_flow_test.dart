import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/widgets/invite_share_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_qr_code.dart';
import 'package:spliqo/state/session_providers.dart';

import 'flow_test.dart';
import 'secure_storage_test.dart';

Widget _disableAnimationsBuilder(BuildContext context, Widget? child) {
  return MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  );
}

class _LiveRoomTestNotifier extends SessionRoomNotifier {
  new(super.sessionId, this.initialState, {this.cancelCompleter});

  final SessionRoomState initialState;
  final Completer<void>? cancelCompleter;
  bool resetInviteCalled = false;
  bool leaveCalled = false;
  bool cancelCalled = false;
  String? removedParticipantId;
  String? failedItemId;
  bool completeCalled = false;

  @override
  SessionRoomState build() => initialState;

  void addParticipant(ParticipantModel p) {
    state = state.copyWith(participants: [...state.participants, p]);
  }

  @override
  void setInitialInvite(SessionInviteModel invite) {
    if (state.activeInvite == null) {
      state = state.copyWith(activeInvite: invite);
    }
  }

  @override
  Future<SessionInviteModel?> ensureInvite({
    bool revokePrevious = false,
  }) async {
    if (revokePrevious) {
      resetInviteCalled = true;
    }
    final next = SessionInviteModel(
      inviteToken: revokePrevious
          ? 'NewRotated256BitToken_0123456789abcdefghijk'
          : 'Initial256BitToken_0123456789abcdefghijklm',
      sessionId: sessionId,
      expiresAt: DateTime.now().toUtc().add(const Duration(days: 7)),
    );
    state = state.copyWith(activeInvite: next);
    return next;
  }

  @override
  Future<void> toggleClaim(String itemId) async {
    final pId = state.currentParticipantId;
    if (pId == null || state.isSelectionCompleted) {
      return;
    }
    if (failedItemId == itemId) {
      state = state.copyWith(
        errorMessage: 'Selection is locked or room has advanced.',
      );
      return;
    }
    final exists = state.isItemClaimedByMe(itemId);
    final next = exists
        ? state.claims
              .where((c) => !(c.itemId == itemId && c.participantId == pId))
              .toList()
        : [
            ...state.claims,
            ClaimModel(
              id: 'c_${itemId}_$pId',
              sessionId: sessionId,
              itemId: itemId,
              participantId: pId,
              source: ClaimSource.self,
            ),
          ];
    state = state.copyWith(claims: next, errorMessage: null);
  }

  @override
  Future<void> completeSelection() async {
    completeCalled = true;
    final updated = state.participants.map((p) {
      if (p.id == state.currentParticipantId) {
        return p.copyWith(selectionCompletedAt: DateTime.now());
      }
      return p;
    }).toList();
    state = state.copyWith(participants: updated);
  }

  @override
  Future<bool> leaveRoom() async {
    leaveCalled = true;
    return true;
  }

  @override
  Future<bool> cancelRoom() async {
    cancelCalled = true;
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    if (cancelCompleter != null) {
      await cancelCompleter!.future;
    }
    state = state.copyWith(
      isMutatingRoom: false,
      session: state.session?.copyWith(status: SessionStatus.cancelled),
    );
    return true;
  }

  @override
  Future<bool> removeParticipant(String participantId) async {
    removedParticipantId = participantId;
    state = state.copyWith(
      participants: state.participants
          .where((p) => p.id != participantId)
          .toList(),
      claims: state.claims
          .where((c) => c.participantId != participantId)
          .toList(),
    );
    return true;
  }

  @override
  Future<void> refresh() async {}
}

class _ConcurrentClaimRepo extends FakeSessionRepository {
  new({
    required super.session,
    required super.participants,
    required this.itemACompleter,
    required this.itemBCompleter,
  });

  final Completer<void> itemACompleter;
  final Completer<void> itemBCompleter;

  @override
  Future<void> claimItem({
    required String sessionId,
    required String itemId,
    required String participantId,
  }) async {
    if (itemId == 'item-1') {
      await itemACompleter.future;
      throw Exception('selection_locked');
    }
    if (itemId == 'item-2') {
      await itemBCompleter.future;
    }
    await super.claimItem(
      sessionId: sessionId,
      itemId: itemId,
      participantId: participantId,
    );
  }
}

void main() {
  const sessionId = 'sess-live-001';
  const hostId = '00000000-0000-0000-0000-00000000000a';
  const guestBId = '00000000-0000-0000-0000-00000000000b';
  const guestCId = '00000000-0000-0000-0000-00000000000c';

  const host = ParticipantModel(
    id: hostId,
    sessionId: sessionId,
    userId: 'u-host',
    role: ParticipantRole.host,
    displayName: 'Alice',
  );
  const guestB = ParticipantModel(
    id: guestBId,
    sessionId: sessionId,
    userId: 'u-b',
    role: ParticipantRole.participant,
    displayName: 'Bob',
  );
  const guestC = ParticipantModel(
    id: guestCId,
    sessionId: sessionId,
    userId: 'u-c',
    role: ParticipantRole.participant,
    displayName: 'Cara',
  );

  const session = SessionModel(
    id: sessionId,
    hostId: 'u-host',
    title: 'Paragon Dinner',
    currency: 'INR',
    subtotalPaise: 10000,
    taxPaise: 500,
    serviceChargePaise: 0,
    discountPaise: 0,
    roundOffPaise: 0,
    totalPaise: 10500,
    status: SessionStatus.active,
    revision: 1,
    items: [
      BillItemModel(
        id: 'item-1',
        sessionId: sessionId,
        position: 0,
        name: 'Shared Pizza',
        pricePaise: 10000,
      ),
    ],
  );

  final invite = SessionInviteModel(
    inviteToken: 'Initial256BitToken_0123456789abcdefghijklm',
    sessionId: sessionId,
    expiresAt: DateTime.now().toUtc().add(const Duration(days: 7)),
  );

  group('InviteShareSheet live QR & counter', () {
    testWidgets(
      'renders 256-bit Spliqo QR, live joined count updates, and resets invite',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final notifier = _LiveRoomTestNotifier(
          sessionId,
          SessionRoomState(
            session: session,
            participants: const [host],
            currentParticipantId: hostId,
            activeInvite: invite,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => notifier),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: _disableAnimationsBuilder,
              home: const Scaffold(
                body: InviteShareSheet(
                  sessionId: sessionId,
                  sessionTitle: 'Paragon Dinner',
                  isInitialLaunch: true,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SpliqoQrCode), findsOneWidget);
        final qr = tester.widget<SpliqoQrCode>(find.byType(SpliqoQrCode));
        expect(qr.data, equals('devakesu-spliqo://join/${invite.inviteToken}'));
        expect(find.text('1 joined'), findsOneWidget);
        expect(find.text(AppStrings.inviteWaitingSubtitle), findsOneWidget);
        expect(find.text(AppStrings.inviteStartClaimingCTA), findsOneWidget);

        // Friend joins live -> count and avatar chip update immediately below QR
        notifier.addParticipant(guestB);
        await tester.pumpAndSettle();
        expect(find.text('2 joined'), findsOneWidget);
        expect(find.text('Bob'), findsOneWidget);

        // Host resets QR & Link via confirmation dialog
        final resetBtn = find.byKey(const ValueKey('invite_reset_link_btn'));
        await tester.ensureVisible(resetBtn);
        await tester.tap(resetBtn);
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.inviteResetTitle), findsOneWidget);
        await tester.tap(find.text(AppStrings.inviteResetConfirmCTA));
        await tester.pumpAndSettle();

        expect(notifier.resetInviteCalled, isTrue);
        final updatedQr = tester.widget<SpliqoQrCode>(
          find.byType(SpliqoQrCode),
        );
        expect(updatedQr.data, contains('NewRotated256BitToken'));
      },
    );
  });

  group('ActiveRoomScreen Model C math, controls & responsive layout', () {
    test('uses splitExact Largest Remainder for 3-way ₹100.00 shared item', () {
      const sharedClaims = [
        ClaimModel(
          id: 'c1',
          sessionId: sessionId,
          itemId: 'item-1',
          participantId: hostId,
          source: ClaimSource.self,
        ),
        ClaimModel(
          id: 'c2',
          sessionId: sessionId,
          itemId: 'item-1',
          participantId: guestBId,
          source: ClaimSource.self,
        ),
        ClaimModel(
          id: 'c3',
          sessionId: sessionId,
          itemId: 'item-1',
          participantId: guestCId,
          source: ClaimSource.self,
        ),
      ];

      const stateA = SessionRoomState(
        session: session,
        participants: [host, guestB, guestC],
        claims: sharedClaims,
        currentParticipantId: hostId,
      );
      const stateB = SessionRoomState(
        session: session,
        participants: [host, guestB, guestC],
        claims: sharedClaims,
        currentParticipantId: guestBId,
      );
      expect(stateA.myItemsSubtotalPaise, equals(3334));
      expect(stateB.myItemsSubtotalPaise, equals(3333));
      expect(stateA.estimatedSharePaise, equals(3501));
    });

    test(
      'concurrent multi-item toggleClaim rolls back ONLY failed item',
      () async {
        const twoItemSession = SessionModel(
          id: sessionId,
          hostId: 'u-host',
          title: 'Two Dishes',
          currency: 'INR',
          subtotalPaise: 10000,
          taxPaise: 0,
          serviceChargePaise: 0,
          discountPaise: 0,
          roundOffPaise: 0,
          totalPaise: 10000,
          status: SessionStatus.active,
          revision: 1,
          items: [
            BillItemModel(
              id: 'item-1',
              sessionId: sessionId,
              position: 0,
              name: 'Dish A',
              pricePaise: 5000,
            ),
            BillItemModel(
              id: 'item-2',
              sessionId: sessionId,
              position: 1,
              name: 'Dish B',
              pricePaise: 5000,
            ),
          ],
        );

        final itemACompleter = Completer<void>();
        final itemBCompleter = Completer<void>();
        final repo = _ConcurrentClaimRepo(
          session: twoItemSession,
          participants: const [host, guestB],
          itemACompleter: itemACompleter,
          itemBCompleter: itemBCompleter,
        );

        final container = ProviderContainer(
          overrides: [sessionRepositoryProvider.overrideWithValue(repo)],
        );
        addTearDown(container.dispose);

        final sub = container.listen(sessionRoomProvider(sessionId), (_, _) {});
        addTearDown(sub.close);

        // Allow _init() initial fetch to complete cleanly.
        await Future<void>.delayed(Duration.zero);
        await Future<void>.delayed(Duration.zero);

        final notifier = container.read(
          sessionRoomProvider(sessionId).notifier,
        );
        final toggleA = notifier.toggleClaim('item-1');
        final toggleB = notifier.toggleClaim('item-2');

        // Both optimistic claims appear immediately.
        var s = container.read(sessionRoomProvider(sessionId));
        expect(s.isItemClaimedByMe('item-1'), isTrue);
        expect(s.isItemClaimedByMe('item-2'), isTrue);

        // Dish B succeeds first, Dish A fails after -> ONLY Dish A rolls back.
        itemBCompleter.complete();
        await toggleB;
        itemACompleter.complete();
        await toggleA;

        s = container.read(sessionRoomProvider(sessionId));
        expect(s.isItemClaimedByMe('item-1'), isFalse);
        expect(s.isItemClaimedByMe('item-2'), isTrue);
        expect(s.pendingItemIds, isEmpty);
        expect(s.errorMessage, isNotNull);
      },
    );

    testWidgets(
      'shows zero-item Done confirmation and solo-host completed banner',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final notifier = _LiveRoomTestNotifier(
          sessionId,
          SessionRoomState(
            session: session,
            participants: const [host],
            currentParticipantId: hostId,
            activeInvite: invite,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => notifier),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: _disableAnimationsBuilder,
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(AppStrings.doneSelectingCTA));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.zeroItemsDoneTitle), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('zero_items_confirm_done_btn')),
        );
        await tester.pumpAndSettle();

        expect(notifier.completeCalled, isTrue);
        expect(find.text(AppStrings.soloHostCompletedBanner), findsOneWidget);
      },
    );

    testWidgets(
      'renders wide 2-pane layout with inline host QR and participant remove action',
      (tester) async {
        tester.view.physicalSize = const Size(960, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final notifier = _LiveRoomTestNotifier(
          sessionId,
          SessionRoomState(
            session: session,
            participants: const [host, guestB],
            currentParticipantId: hostId,
            activeInvite: invite,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => notifier),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: _disableAnimationsBuilder,
              home: const ActiveRoomScreen(
                sessionId: sessionId,
                showInviteOnStart: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('wide_rail_qr_card')), findsOneWidget);
        expect(find.byType(SpliqoQrCode), findsOneWidget);
        expect(find.text('Bob'), findsOneWidget);

        await tester.tap(find.byTooltip(AppStrings.removeParticipantTooltip));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.removeParticipantTitle), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('confirm_remove_participant_btn')),
        );
        await tester.pumpAndSettle();

        expect(notifier.removedParticipantId, equals(guestBId));
      },
    );

    testWidgets('participant leaves split via overflow menu confirmation', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final notifier = _LiveRoomTestNotifier(
        sessionId,
        const SessionRoomState(
          session: session,
          participants: [host, guestB],
          currentParticipantId: guestBId,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionRoomProvider(sessionId).overrideWith(() => notifier),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            builder: _disableAnimationsBuilder,
            home: const ActiveRoomScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('active_room_leave_btn')));
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.leaveSplitTitle), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('confirm_leave_split_btn')));
      await tester.pumpAndSettle();
      expect(notifier.leaveCalled, isTrue);
    });

    testWidgets('host cancels split via overflow menu confirmation', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final cancelCompleter = Completer<void>();
      final notifier = _LiveRoomTestNotifier(
        sessionId,
        SessionRoomState(
          session: session,
          participants: const [host, guestB],
          currentParticipantId: hostId,
          activeInvite: invite,
        ),
        cancelCompleter: cancelCompleter,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionRoomProvider(sessionId).overrideWith(() => notifier),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            builder: _disableAnimationsBuilder,
            home: const ActiveRoomScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('active_room_cancel_btn')));
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.cancelSplitTitle), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('confirm_cancel_split_btn')));
      await tester.pump();

      expect(find.text('Cancelling...'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(SpliqoDialog),
          matching: find.byType(SpliqoProgressIndicator),
        ),
        findsOneWidget,
      );
      final keepBtn = tester.widget<OutlinedButton>(
        find.widgetWithText(OutlinedButton, AppStrings.keepSplitCTA),
      );
      expect(keepBtn.onPressed, isNull);

      cancelCompleter.complete();
      await tester.pumpAndSettle();
      expect(notifier.cancelCalled, isTrue);
      expect(find.text('Cancelling...'), findsNothing);
    });

    testWidgets(
      'compact 360x800 host layout renders header controls without overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final notifier = _LiveRoomTestNotifier(
          sessionId,
          SessionRoomState(
            session: session,
            participants: const [host, guestB],
            currentParticipantId: hostId,
            activeInvite: invite,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => notifier),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: _disableAnimationsBuilder,
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('active_room_qr_btn')),
          findsOneWidget,
        );
        expect(find.byTooltip('Force Lock Room'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('active_room_cancel_btn')),
          findsOneWidget,
        );
        expect(find.byTooltip('More options'), findsNothing);
        expect(find.byIcon(Icons.refresh_rounded), findsNothing);
        expect(find.text('Live Sync'), findsNothing);
        expect(tester.takeException(), isNull);

        // Participants sheet shows icon badge before title and food-icon avatars
        await tester.tap(find.text('2 Participants'));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.groups_rounded), findsOneWidget);
        expect(find.text('Participants'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('renders terminal views for cancelled and removed sessions', (
      tester,
    ) async {
      final cancelledNotifier = _LiveRoomTestNotifier(
        sessionId,
        SessionRoomState(
          session: session.copyWith(status: SessionStatus.cancelled),
          participants: const [host],
          currentParticipantId: hostId,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sessionRoomProvider(sessionId)
                .overrideWith(() => cancelledNotifier),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            builder: _disableAnimationsBuilder,
            home: const ActiveRoomScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.terminalCancelledTitle), findsOneWidget);

      final removedNotifier = _LiveRoomTestNotifier(
        sessionId,
        const SessionRoomState(
          session: session,
          participants: [host],
          isRemovedFromSession: true,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            sessionRoomProvider(sessionId).overrideWith(() => removedNotifier),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            builder: _disableAnimationsBuilder,
            home: const ActiveRoomScreen(sessionId: sessionId),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.terminalRemovedTitle), findsOneWidget);
    });

    testWidgets(
      'Continue to Split activates draft, mints 256-bit invite, and opens ActiveRoom + QR sheet',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1100);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final storage = SecureStorageService(
          storage: FakeFlutterSecureStorage(),
        );
        final draft = session.copyWith(status: SessionStatus.draft);
        final fakeRepo = FakeSessionRepository(session: draft);
        final roomNotifier = _LiveRoomTestNotifier(
          sessionId,
          SessionRoomState(
            session: session,
            participants: const [host],
            currentParticipantId: hostId,
            activeInvite: invite,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(storage),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
              sessionRoomProvider(sessionId).overrideWith(() => roomNotifier),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: _disableAnimationsBuilder,
              home: FoodBillFormScreen(
                args: FoodBillRouteArgs(
                  mode: FoodBillEntryMode.manual,
                  initialSession: draft,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(AppStrings.foodBillContinueToSplitCTA));
        await tester.pumpAndSettle();

        expect(fakeRepo.activated, isTrue);
        expect(fakeRepo.createInviteCalls, equals(1));
        expect(find.byType(ActiveRoomScreen), findsOneWidget);
        expect(find.byType(InviteShareSheet), findsOneWidget);
        expect(find.byType(SpliqoQrCode), findsOneWidget);
      },
    );
  });
}
