import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/state/session_providers.dart';

class TestHostControlsNotifier extends SessionRoomNotifier {
  new(super.sessionId, this.initialState, {this.lockCompleter});

  final SessionRoomState initialState;
  final Completer<void>? lockCompleter;
  bool lockCalled = false;
  bool reopenCalled = false;

  @override
  SessionRoomState build() => initialState;

  @override
  Future<void> lockRoom() async {
    lockCalled = true;
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    if (lockCompleter != null) {
      await lockCompleter!.future;
    }
    state = state.copyWith(
      isMutatingRoom: false,
      session: state.session?.copyWith(status: SessionStatus.reviewing),
    );
  }

  @override
  Future<void> reopenRoom() async {
    reopenCalled = true;
    state = state.copyWith(
      session: state.session?.copyWith(status: SessionStatus.active),
    );
  }

  @override
  Future<void> refresh() async {}
}

class FakeHostSessionRepo implements SessionRepository {
  bool repoReopenCalled = false;

  @override
  Future<SessionModel> reopenRoom(String sessionId) async {
    repoReopenCalled = true;
    return const SessionModel(
      id: 'sess-1',
      hostId: 'u-host',
      title: 'Lunch',
      currency: 'INR',
      subtotalPaise: 1000,
      taxPaise: 0,
      serviceChargePaise: 0,
      discountPaise: 0,
      roundOffPaise: 0,
      totalPaise: 1000,
      status: SessionStatus.active,
      revision: 0,
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const sessionId = 'sess-123';

  const hostParticipant = ParticipantModel(
    id: 'p-host',
    sessionId: sessionId,
    userId: 'u-host',
    displayName: 'Alice Host',
    role: ParticipantRole.host,
  );

  const guestParticipant = ParticipantModel(
    id: 'p-guest',
    sessionId: sessionId,
    userId: 'u-guest',
    displayName: 'Bob Guest',
    role: ParticipantRole.participant,
  );

  const activeSession = SessionModel(
    id: sessionId,
    hostId: 'u-host',
    title: 'Pizza Party',
    currency: 'INR',
    subtotalPaise: 50000,
    taxPaise: 0,
    serviceChargePaise: 0,
    discountPaise: 0,
    roundOffPaise: 0,
    totalPaise: 50000,
    status: SessionStatus.active,
    revision: 0,
    items: [
      BillItemModel(
        id: 'i-1',
        sessionId: sessionId,
        name: 'Margherita Pizza',
        pricePaise: 50000,
        position: 0,
      ),
    ],
  );

  group('Active Room Host Controls & Reopen Tests', () {
    testWidgets(
      'host triggers Force Lock Room from AppBar with confirmation dialog',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final notifier = TestHostControlsNotifier(
          sessionId,
          const SessionRoomState(
            session: activeSession,
            participants: [hostParticipant, guestParticipant],
            currentParticipantId: 'p-host',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => notifier),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );

        // Verify Force Lock Room icon exists for host
        final lockButton = find.byTooltip('Force Lock Room');
        expect(lockButton, findsOneWidget);

        await tester.tap(lockButton);
        await tester.pumpAndSettle();

        // Verify confirmation dialog
        expect(find.text('Force Lock Room?'), findsOneWidget);
        expect(
          find.textContaining(
            'Any participants who have not tapped "Done Selecting"',
          ),
          findsOneWidget,
        );

        // Confirm lock
        await tester.tap(find.widgetWithText(ElevatedButton, 'Lock Room'));
        await tester.pumpAndSettle();

        expect(notifier.lockCalled, isTrue);
        // Host auto-redirects to HostReviewScreen on active -> reviewing transition.
        expect(find.byType(HostReviewScreen), findsOneWidget);
      },
    );

    testWidgets('non-host does not see Force Lock Room button', (tester) async {
      final guestNotifier = TestHostControlsNotifier(
        sessionId,
        const SessionRoomState(
          session: activeSession,
          participants: [hostParticipant, guestParticipant],
          currentParticipantId: 'p-guest',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionRoomProvider(sessionId).overrideWith(() => guestNotifier),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const ActiveRoomScreen(sessionId: sessionId),
          ),
        ),
      );

      expect(find.byTooltip('Force Lock Room'), findsNothing);
    });

    testWidgets('host reopens room from HostReviewScreen with confirmation', (
      tester,
    ) async {
      final fakeRepo = FakeHostSessionRepo();
      final reviewingNotifier = TestHostControlsNotifier(
        sessionId,
        SessionRoomState(
          session: activeSession.copyWith(status: SessionStatus.reviewing),
          participants: const [hostParticipant, guestParticipant],
          currentParticipantId: 'p-host',
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sessionRepositoryProvider.overrideWithValue(fakeRepo),
            sessionRoomProvider(sessionId)
                .overrideWith(() => reviewingNotifier),
          ],
          child: const MaterialApp(
            home: HostReviewScreen(sessionId: sessionId),
          ),
        ),
      );

      // Verify Reopen action exists in AppBar
      expect(find.text('Reopen'), findsOneWidget);

      await tester.tap(find.text('Reopen'));
      await tester.pumpAndSettle();

      // Verify confirmation dialog
      expect(find.text('Reopen Room?'), findsOneWidget);
      expect(
        find.textContaining(
          'Reopening the room moves the session back to active selection',
        ),
        findsOneWidget,
      );

      // Confirm reopen
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reopen Room'));
      await tester.pumpAndSettle();

      expect(fakeRepo.repoReopenCalled, isTrue);
      // Reopen replaces HostReviewScreen with ActiveRoomScreen (no stale review page underneath).
      expect(find.byType(ActiveRoomScreen), findsOneWidget);
      expect(find.byType(HostReviewScreen), findsNothing);
    });

    testWidgets(
      'ActiveRoomScreen -> HostReviewScreen replaces route so Back returns directly to Home without double navigation',
      (tester) async {
        final hostNotifier = TestHostControlsNotifier(
          sessionId,
          const SessionRoomState(
            session: activeSession,
            participants: [hostParticipant, guestParticipant],
            currentParticipantId: 'p-host',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => hostNotifier),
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
                      onPressed: () {
                        Navigator.of(ctx).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                const ActiveRoomScreen(sessionId: sessionId),
                          ),
                        );
                      },
                      child: const Text('Open Room'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        // Push ActiveRoomScreen on top of Root/Home.
        await tester.tap(find.text('Open Room'));
        await tester.pumpAndSettle();
        expect(find.byType(ActiveRoomScreen), findsOneWidget);

        // Trigger active -> reviewing transition via Force Lock.
        await tester.tap(find.byTooltip('Force Lock Room'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Lock Room'));
        await tester.pumpAndSettle();

        // ActiveRoomScreen is replaced (disposed), leaving only [Root, HostReviewScreen].
        expect(find.byType(HostReviewScreen), findsOneWidget);
        expect(find.byType(ActiveRoomScreen), findsNothing);

        // Pressing Back from HostReviewScreen returns directly to Root (not ActiveRoomScreen).
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('Open Room'), findsOneWidget);
        expect(find.byType(ActiveRoomScreen), findsNothing);
        expect(find.byType(HostReviewScreen), findsNothing);
      },
    );

    testWidgets(
      'Force Lock Room is disabled for solo host in header and participants sheet',
      (tester) async {
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final soloNotifier = TestHostControlsNotifier(
          sessionId,
          const SessionRoomState(
            session: activeSession,
            participants: [hostParticipant],
            currentParticipantId: 'p-host',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => soloNotifier),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final headerBtn = tester.widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.lock_clock_outlined),
        );
        expect(headerBtn.onPressed, isNull);

        await tester.tap(find.text('1 Participants'));
        await tester.pumpAndSettle();

        expect(
          find.text('Invite at least 1 other person before locking the room.'),
          findsOneWidget,
        );
        final sheetBtn = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Force Lock Room'),
        );
        expect(sheetBtn.onPressed, isNull);
        expect(soloNotifier.lockCalled, isFalse);
      },
    );

    testWidgets(
      'confirming Force Lock shows loading state in dialog until review screen appears',
      (tester) async {
        final lockCompleter = Completer<void>();
        final hostNotifier = TestHostControlsNotifier(
          sessionId,
          const SessionRoomState(
            session: activeSession,
            participants: [hostParticipant, guestParticipant],
            currentParticipantId: 'p-host',
          ),
          lockCompleter: lockCompleter,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => hostNotifier),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('Force Lock Room'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Lock Room'));
        await tester.pump();

        expect(find.text('Locking room...'), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SpliqoDialog),
            matching: find.byType(SpliqoProgressIndicator),
          ),
          findsOneWidget,
        );
        final cancelBtn = tester.widget<OutlinedButton>(
          find.widgetWithText(OutlinedButton, 'Cancel'),
        );
        expect(cancelBtn.onPressed, isNull);

        lockCompleter.complete();
        await tester.pumpAndSettle();

        expect(hostNotifier.lockCalled, isTrue);
        expect(find.byType(HostReviewScreen), findsOneWidget);
        expect(find.text('Locking room...'), findsNothing);
      },
    );

    testWidgets(
      'host who already locked selection can still force lock room via banner, header, and sheet',
      (tester) async {
        tester.view.physicalSize = const Size(430, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final completedHost = hostParticipant.copyWith(
          selectionCompletedAt: DateTime.utc(2026, 12, 23),
        );
        final hostNotifier = TestHostControlsNotifier(
          sessionId,
          SessionRoomState(
            session: activeSession,
            participants: [completedHost, guestParticipant],
            currentParticipantId: 'p-host',
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionRoomProvider(sessionId).overrideWith(() => hostNotifier),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const ActiveRoomScreen(sessionId: sessionId),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // AppBar Force Lock icon stays enabled.
        final headerBtn = tester.widget<IconButton>(
          find.widgetWithIcon(IconButton, Icons.lock_clock_outlined),
        );
        expect(headerBtn.onPressed, isNotNull);

        // Waiting banner with Force Lock action is visible.
        expect(
          find.text("You're done! Waiting for 1 other participant."),
          findsOneWidget,
        );
        expect(find.text('Force Lock'), findsOneWidget);

        // Participants sheet also keeps Force Lock Room enabled.
        await tester.tap(find.text('2 Participants'));
        await tester.pumpAndSettle();
        final sheetBtn = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Force Lock Room'),
        );
        expect(sheetBtn.onPressed, isNotNull);
        Navigator.of(tester.element(find.text('Force Lock Room'))).pop();
        await tester.pumpAndSettle();

        // Trigger Force Lock from the banner and confirm.
        await tester.tap(find.text('Force Lock'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Lock Room'));
        await tester.pumpAndSettle();

        expect(hostNotifier.lockCalled, isTrue);
        expect(find.byType(HostReviewScreen), findsOneWidget);
      },
    );
  });
}
