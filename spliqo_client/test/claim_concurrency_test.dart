import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakeAuth {
  final currentUser = const User(
    id: 'user-me',
    appMetadata: {},
    userMetadata: {},
    aud: 'authenticated',
    createdAt: '2026-12-23T00:00:00Z',
  );
}

class _FakeSupabaseClient implements SupabaseClient {
  @override
  GoTrueClient get auth => _FakeGoTrueClient();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeGoTrueClient implements GoTrueClient {
  final _auth = _FakeAuth();

  @override
  User? get currentUser => _auth.currentUser;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConcurrencySessionRepo implements SessionRepository {
  new({required this.session, required this.participants});

  final SessionModel session;
  final List<ParticipantModel> participants;

  List<ClaimModel> serverClaims = <ClaimModel>[];
  final List<String> ops = <String>[];

  Future<void> Function(String itemId)? onClaim;
  Future<void> Function(String itemId)? onUnclaim;
  Future<List<ClaimModel>> Function()? onFetchClaims;
  Future<void> Function()? onComplete;

  @override
  Future<SessionModel> fetchSession(String sessionId) async => session;

  @override
  Future<List<ParticipantModel>> fetchParticipants(String sessionId) async =>
      participants;

  @override
  Future<List<ClaimModel>> fetchClaims(String sessionId) async {
    if (onFetchClaims != null) {
      return await onFetchClaims!();
    }
    return List<ClaimModel>.from(serverClaims);
  }

  @override
  Future<List<SettlementModel>> fetchSettlements(String sessionId) async =>
      const [];

  @override
  Future<void> claimItem({
    required String sessionId,
    required String itemId,
    required String participantId,
  }) async {
    ops.add('claim:$itemId');
    if (onClaim != null) {
      await onClaim!(itemId);
    }
    if (!serverClaims.any(
      (c) => c.itemId == itemId && c.participantId == participantId,
    )) {
      serverClaims = [
        ...serverClaims,
        ClaimModel(
          id: 'srv_${itemId}_$participantId',
          sessionId: sessionId,
          itemId: itemId,
          participantId: participantId,
          source: ClaimSource.self,
        ),
      ];
    }
  }

  @override
  Future<void> unclaimItem({
    required String sessionId,
    required String itemId,
    required String participantId,
  }) async {
    ops.add('unclaim:$itemId');
    if (onUnclaim != null) {
      await onUnclaim!(itemId);
    }
    serverClaims = serverClaims
        .where((c) => !(c.itemId == itemId && c.participantId == participantId))
        .toList();
  }

  @override
  Future<void> completeMySelection(String sessionId) async {
    ops.add('complete');
    if (onComplete != null) {
      await onComplete!();
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _flushMicrotasks() async {
  for (var i = 0; i < 6; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  const sessionId = 'sess-conc-1';
  const meId = 'part-me';
  const otherId = 'part-other';

  const session = SessionModel(
    id: sessionId,
    hostId: 'user-me',
    title: 'Concurrency Cafe',
    currency: 'INR',
    subtotalPaise: 40000,
    taxPaise: 0,
    serviceChargePaise: 0,
    discountPaise: 0,
    roundOffPaise: 0,
    totalPaise: 40000,
    status: SessionStatus.active,
    revision: 1,
    items: [
      BillItemModel(
        id: 'item-a',
        sessionId: sessionId,
        position: 0,
        name: 'Item A',
        pricePaise: 20000,
      ),
      BillItemModel(
        id: 'item-b',
        sessionId: sessionId,
        position: 1,
        name: 'Item B',
        pricePaise: 20000,
      ),
    ],
  );

  const me = ParticipantModel(
    id: meId,
    sessionId: sessionId,
    userId: 'user-me',
    role: ParticipantRole.host,
    displayName: 'Me',
  );
  const other = ParticipantModel(
    id: otherId,
    sessionId: sessionId,
    userId: 'user-other',
    role: ParticipantRole.participant,
    displayName: 'Other',
  );

  ProviderContainer createContainer(_ConcurrencySessionRepo repo) {
    final container = ProviderContainer(
      overrides: [
        sessionRepositoryProvider.overrideWithValue(repo),
        supabaseClientProvider.overrideWithValue(_FakeSupabaseClient()),
      ],
    );
    // Keep the autoDispose provider alive for the duration of the test, just
    // like a mounted ActiveRoomScreen watching it.
    final sub = container.listen(sessionRoomProvider(sessionId), (_, _) {});
    addTearDown(() {
      sub.close();
      container.dispose();
    });
    return container;
  }

  group('SessionRoomNotifier claim concurrency', () {
    test('stale RLS snapshot never auto-unselects a concurrently toggled item', () async {
      final repo = _ConcurrencySessionRepo(
        session: session,
        participants: const [me, other],
      );
      final staleFetchStarted = Completer<void>();
      final releaseStaleFetch = Completer<void>();
      var fetchCallCount = 0;

      repo.onFetchClaims = () async {
        fetchCallCount++;
        // Call 1 is initial load; call 2 is the stale resync triggered after A.
        if (fetchCallCount == 2) {
          staleFetchStarted.complete();
          await releaseStaleFetch.future;
          // Snapshot only saw Item A — must NOT revert Item B!
          return const [
            ClaimModel(
              id: 'srv_item-a_part-me',
              sessionId: sessionId,
              itemId: 'item-a',
              participantId: meId,
              source: ClaimSource.self,
            ),
          ];
        }
        return List<ClaimModel>.from(repo.serverClaims);
      };

      final container = createContainer(repo);
      final notifier = container.read(sessionRoomProvider(sessionId).notifier);
      await _flushMicrotasks();

      // Tap A first and let it commit.
      await notifier.toggleClaim('item-a');
      expect(
        container
            .read(sessionRoomProvider(sessionId))
            .isItemClaimedByMe('item-a'),
        isTrue,
      );

      // Start a resync (captures snapshot epoch before B commits).
      final resyncFuture = Future<void>.sync(notifier.onAppResumed);
      await staleFetchStarted.future;

      // While stale resync is in flight, tap B and let it commit.
      await notifier.toggleClaim('item-b');
      expect(
        container
            .read(sessionRoomProvider(sessionId))
            .isItemClaimedByMe('item-b'),
        isTrue,
      );

      // Release stale snapshot ([item-a] only). Item B must remain selected!
      releaseStaleFetch.complete();
      await resyncFuture;
      await _flushMicrotasks();

      final state = container.read(sessionRoomProvider(sessionId));
      expect(state.isItemClaimedByMe('item-a'), isTrue);
      expect(state.isItemClaimedByMe('item-b'), isTrue);
      expect(fetchCallCount, greaterThanOrEqualTo(3));
    });

    test('rapid tap-then-undo on same item coalesces cleanly without dropping second tap', () async {
      final repo = _ConcurrencySessionRepo(
        session: session,
        participants: const [me, other],
      );
      final firstClaimStarted = Completer<void>();
      final releaseFirstClaim = Completer<void>();
      repo.onClaim = (itemId) async {
        if (itemId == 'item-a' && !firstClaimStarted.isCompleted) {
          firstClaimStarted.complete();
          await releaseFirstClaim.future;
        }
      };

      final container = createContainer(repo);
      final notifier = container.read(sessionRoomProvider(sessionId).notifier);
      await _flushMicrotasks();

      final firstTap = notifier.toggleClaim('item-a');
      await firstClaimStarted.future;
      expect(
        container
            .read(sessionRoomProvider(sessionId))
            .isItemClaimedByMe('item-a'),
        isTrue,
      );

      // Second tap while first claim is still in flight: UI flips immediately.
      final secondTap = notifier.toggleClaim('item-a');
      expect(
        container
            .read(sessionRoomProvider(sessionId))
            .isItemClaimedByMe('item-a'),
        isFalse,
      );

      releaseFirstClaim.complete();
      await Future.wait([firstTap, secondTap]);

      expect(repo.ops, equals(['claim:item-a', 'unclaim:item-a']));
      expect(
        container
            .read(sessionRoomProvider(sessionId))
            .isItemClaimedByMe('item-a'),
        isFalse,
      );
      expect(repo.serverClaims, isEmpty);
    });

    test('preserves another participant claim on the same item during local toggle', () async {
      final repo = _ConcurrencySessionRepo(
        session: session,
        participants: const [me, other],
      );
      final claimStarted = Completer<void>();
      final releaseClaim = Completer<void>();
      repo.onClaim = (_) async {
        claimStarted.complete();
        await releaseClaim.future;
      };
      var fetchCount = 0;
      repo.onFetchClaims = () async {
        fetchCount++;
        if (fetchCount >= 2) {
          return const [
            ClaimModel(
              id: 'srv_item-a_part-other',
              sessionId: sessionId,
              itemId: 'item-a',
              participantId: otherId,
              source: ClaimSource.self,
            ),
          ];
        }
        return const [];
      };

      final container = createContainer(repo);
      final notifier = container.read(sessionRoomProvider(sessionId).notifier);
      await _flushMicrotasks();

      final tap = notifier.toggleClaim('item-a');
      await claimStarted.future;

      notifier.onAppResumed();
      await _flushMicrotasks();

      final midState = container.read(sessionRoomProvider(sessionId));
      final claimants = midState
          .getClaimantsForItem('item-a')
          .map((p) => p.id)
          .toSet();
      expect(claimants, equals({meId, otherId}));

      releaseClaim.complete();
      await tap;
    });

    test(
      'completeSelection waits for in-flight claimItem before calling RPC',
      () async {
        final repo = _ConcurrencySessionRepo(
          session: session,
          participants: const [me, other],
        );
        final claimStarted = Completer<void>();
        final releaseClaim = Completer<void>();
        repo.onClaim = (_) async {
          claimStarted.complete();
          await releaseClaim.future;
        };

        final container = createContainer(repo);
        final notifier = container.read(
          sessionRoomProvider(sessionId).notifier,
        );
        await _flushMicrotasks();

        final tap = notifier.toggleClaim('item-a');
        await claimStarted.future;

        final completeFuture = notifier.completeSelection();
        await _flushMicrotasks();
        expect(repo.ops.contains('complete'), isFalse);

        releaseClaim.complete();
        await Future.wait([tap, completeFuture]);

        expect(repo.ops, equals(['claim:item-a', 'complete']));
      },
    );

    test('failed claim on item B rolls back only item B while keeping item A selected', () async {
      final repo =
          _ConcurrencySessionRepo(
              session: session,
              participants: const [me, other],
            )
            ..onClaim = (itemId) async {
              if (itemId == 'item-b') {
                throw Exception('network failure');
              }
            };

      final container = createContainer(repo);
      final notifier = container.read(sessionRoomProvider(sessionId).notifier);
      await _flushMicrotasks();

      await notifier.toggleClaim('item-a');
      await notifier.toggleClaim('item-b');

      final state = container.read(sessionRoomProvider(sessionId));
      expect(state.isItemClaimedByMe('item-a'), isTrue);
      expect(state.isItemClaimedByMe('item-b'), isFalse);
      expect(state.errorMessage, isNotNull);
      expect(state.pendingItemIds, isEmpty);
    });
  });
}
