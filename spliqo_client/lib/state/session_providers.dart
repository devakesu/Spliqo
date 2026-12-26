import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:spliqo/data/repositories/others_repository.dart';
import 'package:spliqo/data/repositories/payment_repository.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/connection_status_pill.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

// -----------------------------------------------------------------------------
// Core Infrastructure Providers
// -----------------------------------------------------------------------------

final Provider<ApiClient> apiClientProvider = Provider<ApiClient>((ref) {
  final supabase = ref.watch(supabaseClientProvider);
  final secureStorage = ref.watch(secureStorageServiceProvider);
  final client = ApiClient(
    tokenProvider: () async {
      final supabaseToken = supabase.auth.currentSession?.accessToken;
      if (supabaseToken != null && supabaseToken.isNotEmpty) {
        return supabaseToken;
      }
      return await secureStorage.getAuthToken();
    },
    onTokenExpired: () async {
      final refreshed = await supabase.auth.refreshSession();
      final token = refreshed.session?.accessToken;
      if (token != null && token.isNotEmpty) {
        await secureStorage.saveAuthToken(token);
        return token;
      }
      return null;
    },
  );
  ref.onDispose(client.close);
  return client;
});

final Provider<SessionRepository> sessionRepositoryProvider =
    Provider<SessionRepository>((ref) {
      return SessionRepository(
        apiClient: ref.watch(apiClientProvider),
        supabaseClient: ref.watch(supabaseClientProvider),
      );
    });

final Provider<PaymentRepository> paymentRepositoryProvider =
    Provider<PaymentRepository>((ref) {
      return PaymentRepository(apiClient: ref.watch(apiClientProvider));
    });

/// Host's own draft sessions (status == draft), ordered most recently updated first.
final FutureProvider<List<SessionModel>> hostDraftSessionsProvider =
    FutureProvider<List<SessionModel>>((ref) async {
      // SECURITY: Key cache to authenticated user id so account switches never
      // surface stale cross-account data.
      ref.watch(authNotifierProvider.select((s) => s.user?.id));
      final repo = ref.watch(sessionRepositoryProvider);
      final drafts = await repo.fetchHostDraftSessions();
      return drafts.where((s) => s.status == SessionStatus.draft).toList();
    });

/// Active/reviewing sessions the signed-in user belongs to (host or participant).
final FutureProvider<List<ActiveSessionSummary>> activeSessionsProvider =
    FutureProvider<List<ActiveSessionSummary>>((ref) async {
      // SECURITY: Key cache to authenticated user id so account switches never
      // surface stale cross-account data.
      ref.watch(authNotifierProvider.select((s) => s.user?.id));
      final repo = ref.watch(sessionRepositoryProvider);
      return await repo.fetchActiveSessions();
    });

// -----------------------------------------------------------------------------
// Session State & Realtime Sync Engine (Section 9 Standards)
// -----------------------------------------------------------------------------

const Object _sentinel = Object();

class SessionRoomState {
  const new({
    this.session,
    this.participants = const [],
    this.claims = const [],
    this.settlements = const [],
    this.payers = const [],
    this.transfers = const [],
    this.currentParticipantId,
    this.activeInvite,
    this.connectionStatus = RealtimeConnectionStatus.live,
    this.isLoading = false,
    this.isMutatingRoom = false,
    this.isInviteLoading = false,
    this.pendingItemIds = const <String>{},
    this.isRemovedFromSession = false,
    this.isDeletedByHost = false,
    this.errorMessage,
  });

  final SessionModel? session;
  final List<ParticipantModel> participants;
  final List<ClaimModel> claims;
  final List<SettlementModel> settlements;
  final List<SessionPayerModel> payers;
  final List<SessionTransferModel> transfers;
  final String? currentParticipantId;
  final SessionInviteModel? activeInvite;
  final RealtimeConnectionStatus connectionStatus;
  final bool isLoading;
  final bool isMutatingRoom;
  final bool isInviteLoading;
  final Set<String> pendingItemIds;
  final bool isRemovedFromSession;
  final bool isDeletedByHost;
  final String? errorMessage;

  ParticipantModel? get currentParticipant {
    if (currentParticipantId == null) {
      return null;
    }
    return participants.cast<ParticipantModel?>().firstWhere(
      (p) => p?.id == currentParticipantId,
      orElse: () => null,
    );
  }

  SettlementModel? get currentSettlement {
    if (currentParticipantId == null) {
      return null;
    }
    return settlements.cast<SettlementModel?>().firstWhere(
      (s) => s?.participantId == currentParticipantId,
      orElse: () => null,
    );
  }

  bool get isHost => currentParticipant?.role == ParticipantRole.host;
  bool get isSelectionCompleted =>
      currentParticipant?.isSelectionCompleted ?? false;
  bool get isSoloHost => isHost && participants.length <= 1;
  bool get isCancelled => session?.status == SessionStatus.cancelled;

  String get hostDisplayName {
    final host = participants.cast<ParticipantModel?>().firstWhere(
      (p) => p?.role == ParticipantRole.host,
      orElse: () => null,
    );
    return host?.displayName ?? 'Host';
  }

  int get completedParticipantsCount =>
      participants.where((p) => p.isSelectionCompleted).length;

  bool isItemClaimedByMe(String itemId) {
    if (currentParticipantId == null) {
      return false;
    }
    return claims.any(
      (c) => c.itemId == itemId && c.participantId == currentParticipantId,
    );
  }

  int get myClaimedItemCount {
    final currentId = currentParticipantId;
    if (currentId == null) {
      return 0;
    }
    final claimableIds = (session?.items ?? const <BillItemModel>[])
        .where((i) => !i.isSharedFee)
        .map((i) => i.id)
        .toSet();
    if (claimableIds.isEmpty) {
      return claims
          .where((c) => c.participantId == currentId)
          .map((c) => c.itemId)
          .toSet()
          .length;
    }
    return claims
        .where(
          (c) =>
              c.participantId == currentId && claimableIds.contains(c.itemId),
        )
        .map((c) => c.itemId)
        .toSet()
        .length;
  }

  int get claimedItemsCount {
    final sessionItems = (session?.items ?? const <BillItemModel>[])
        .where((i) => !i.isSharedFee)
        .toList();
    if (sessionItems.isEmpty) {
      return 0;
    }
    final claimedIds = claims.map((c) => c.itemId).toSet();
    return sessionItems.where((i) => claimedIds.contains(i.id)).length;
  }

  int get unclaimedItemsCount {
    final total = session?.items.where((i) => !i.isSharedFee).length ?? 0;
    final diff = total - claimedItemsCount;
    return diff < 0 ? 0 : diff;
  }

  int get unallocatedSubtotalPaise {
    final sessionItems = session?.items ?? const <BillItemModel>[];
    if (sessionItems.isEmpty) {
      return 0;
    }
    final claimedIds = claims.map((c) => c.itemId).toSet();
    var sum = 0;
    for (final item in sessionItems) {
      if (!item.isSharedFee && !claimedIds.contains(item.id)) {
        sum += item.pricePaise;
      }
    }
    return sum;
  }

  List<ParticipantModel> getClaimantsForItem(String itemId) {
    final claimantIds = claims
        .where((c) => c.itemId == itemId)
        .map((c) => c.participantId)
        .toSet();
    return participants.where((p) => claimantIds.contains(p.id)).toList();
  }

  /// MONEY: Computes caller's exact share of [item] using Largest Remainder
  /// (`splitExact`) with equal weights across unique claimants (matches Backend).
  int? mySharePaiseForItem(BillItemModel item) {
    final myId = currentParticipantId;
    if (myId == null) {
      return null;
    }
    final claimantIds = claims
        .where((c) => c.itemId == item.id)
        .map((c) => c.participantId)
        .toSet();
    if (!claimantIds.contains(myId) || claimantIds.isEmpty) {
      return null;
    }
    final weights = <String, int>{for (final id in claimantIds) id: 1};
    return splitExact(item.pricePaise, weights)[myId];
  }

  /// MONEY: Sum of caller's claimed item shares before tax/adjustments.
  int get myItemsSubtotalPaise {
    final activeSession = session;
    if (activeSession == null ||
        currentParticipantId == null ||
        activeSession.items.isEmpty) {
      return 0;
    }
    var total = 0;
    for (final item in activeSession.items) {
      total += mySharePaiseForItem(item) ?? 0;
    }
    return total;
  }

  /// 0ms instant running estimated share computed strictly against receipt subtotal.
  int get estimatedSharePaise {
    final activeSession = session;
    if (activeSession == null ||
        currentParticipantId == null ||
        activeSession.items.isEmpty) {
      return 0;
    }

    final myItems = myItemsSubtotalPaise;
    if (myItems == 0) {
      return 0;
    }

    try {
      return estimateSharePaise(
        itemsPaise: myItems,
        subtotalPaise: activeSession.subtotalPaise,
        totalPaise: activeSession.totalPaise,
      );
    } on Exception {
      return 0;
    }
  }

  /// Estimated tax/charge/discount delta (signed integer paise) on top of [myItemsSubtotalPaise].
  int get myAdjustmentEstimatePaise {
    final myItems = myItemsSubtotalPaise;
    if (myItems == 0) {
      return 0;
    }
    return estimatedSharePaise - myItems;
  }

  SessionRoomState copyWith({
    SessionModel? session,
    List<ParticipantModel>? participants,
    List<ClaimModel>? claims,
    List<SettlementModel>? settlements,
    List<SessionPayerModel>? payers,
    List<SessionTransferModel>? transfers,
    Object? currentParticipantId = _sentinel,
    Object? activeInvite = _sentinel,
    RealtimeConnectionStatus? connectionStatus,
    bool? isLoading,
    bool? isMutatingRoom,
    bool? isInviteLoading,
    Set<String>? pendingItemIds,
    bool? isRemovedFromSession,
    bool? isDeletedByHost,
    Object? errorMessage = _sentinel,
  }) {
    return SessionRoomState(
      session: session ?? this.session,
      participants: participants ?? this.participants,
      claims: claims ?? this.claims,
      settlements: settlements ?? this.settlements,
      payers: payers ?? this.payers,
      transfers: transfers ?? this.transfers,
      currentParticipantId: identical(currentParticipantId, _sentinel)
          ? this.currentParticipantId
          : currentParticipantId as String?,
      activeInvite: identical(activeInvite, _sentinel)
          ? this.activeInvite
          : activeInvite as SessionInviteModel?,
      connectionStatus: connectionStatus ?? this.connectionStatus,
      isLoading: isLoading ?? this.isLoading,
      isMutatingRoom: isMutatingRoom ?? this.isMutatingRoom,
      isInviteLoading: isInviteLoading ?? this.isInviteLoading,
      pendingItemIds: pendingItemIds ?? this.pendingItemIds,
      isRemovedFromSession: isRemovedFromSession ?? this.isRemovedFromSession,
      isDeletedByHost: isDeletedByHost ?? this.isDeletedByHost,
      errorMessage: identical(errorMessage, _sentinel)
          ? this.errorMessage
          : errorMessage as String?,
    );
  }
}

class _LocalClaimIntent {
  new({
    required this.desiredClaimed,
    required this.rollbackClaimed,
    required this.epoch,
    required this.inFlight,
  });

  bool desiredClaimed;
  bool rollbackClaimed;
  int epoch;
  bool inFlight;
}

class _RoomLifecycleObserver with WidgetsBindingObserver {
  new({required this._onResume});

  final VoidCallback _onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _onResume();
    }
  }
}

class SessionRoomNotifier extends Notifier<SessionRoomState> {
  new(this.sessionId);

  final String sessionId;
  static const Uuid _uuid = Uuid();
  RealtimeChannel? _channel;
  Timer? _debounceTimer;
  _RoomLifecycleObserver? _lifecycleObserver;
  bool _observerRegistered = false;
  bool _hadDisconnect = false;
  bool _isDisposed = false;
  bool _sawParticipantDelete = false;

  // Enterprise-grade concurrency state: per-item intent coalescing and
  // epoch-fenced single-flight RLS reconciliation (prevents claim flicker/revert).
  int _mutationEpoch = 0;
  final Map<String, _LocalClaimIntent> _localClaimIntents =
      <String, _LocalClaimIntent>{};
  final Map<String, Future<void>> _itemWorkers = <String, Future<void>>{};
  bool _rlsFetchInFlight = false;
  bool _rlsResyncNeeded = false;
  int _rlsFetchSeq = 0;
  int _latestAppliedFetchSeq = 0;

  SessionRepository get sessionRepository =>
      ref.read(sessionRepositoryProvider);
  SupabaseClient get supabaseClient => ref.read(supabaseClientProvider);

  @override
  SessionRoomState build() {
    _isDisposed = false;
    final client = supabaseClient;
    final observer = _RoomLifecycleObserver(
      onResume: () {
        if (!_isDisposed && state.session != null) {
          unawaited(_reReadThroughRLS());
        }
      },
    );
    _lifecycleObserver = observer;
    try {
      WidgetsBinding.instance.addObserver(observer);
      _observerRegistered = true;
    } on Object {
      // Pure Dart ProviderContainer tests run without a WidgetsBinding.
      _observerRegistered = false;
    }

    ref.onDispose(() {
      _isDisposed = true;
      _debounceTimer?.cancel();
      if (_observerRegistered && _lifecycleObserver != null) {
        WidgetsBinding.instance.removeObserver(_lifecycleObserver!);
        _observerRegistered = false;
      }
      if (_channel != null) {
        unawaited(client.removeChannel(_channel!));
      }
    });

    unawaited(_init());
    return const SessionRoomState(isLoading: true);
  }

  Future<void> _init() async {
    await _fetchInitialData();
    if (_isDisposed) {
      return;
    }
    try {
      _subscribeRealtime();
    } on Object {
      // Realtime subscription unavailable or mocked
    }
  }

  String? _resolveCurrentParticipantId(List<ParticipantModel> participants) {
    final currentUserId = supabaseClient.auth.currentUser?.id;
    if (currentUserId != null && currentUserId.isNotEmpty) {
      final match = participants.cast<ParticipantModel?>().firstWhere(
        (p) => p?.userId == currentUserId,
        orElse: () => null,
      );
      return match?.id;
    }
    return participants.isNotEmpty ? participants.first.id : null;
  }

  bool _isUserRemoved(List<ParticipantModel> participants) {
    final currentUserId = supabaseClient.auth.currentUser?.id;
    if (currentUserId == null || currentUserId.isEmpty) {
      return false;
    }
    return !participants.any((p) => p.userId == currentUserId);
  }

  Future<void> _fetchInitialData() async {
    try {
      final results = await Future.wait<Object>([
        sessionRepository.fetchSession(sessionId),
        sessionRepository.fetchParticipants(sessionId),
        sessionRepository.fetchClaims(sessionId),
        sessionRepository.fetchSettlements(sessionId),
      ]);
      final session = results[0] as SessionModel;
      final participants = results[1] as List<ParticipantModel>;
      final claims = results[2] as List<ClaimModel>;
      final settlements = results[3] as List<SettlementModel>;

      if (_isDisposed) {
        return;
      }

      final removed = _isUserRemoved(participants);
      final currentId = removed
          ? null
          : _resolveCurrentParticipantId(participants);
      final mergedClaims = _applyLocalClaimOverlay(claims, currentId);

      state = state.copyWith(
        session: session,
        participants: participants,
        claims: mergedClaims,
        settlements: settlements,
        currentParticipantId: currentId,
        isRemovedFromSession: removed,
        isLoading: false,
        errorMessage: null,
      );
      _cancelNotificationIfConfirmedPaid();
      unawaited(_refreshSupplementaryOthersData(session));
    } on Failure catch (f) {
      if (_isDisposed) {
        return;
      }
      state = state.copyWith(isLoading: false, errorMessage: f.message);
    } on Object catch (e, st) {
      if (_isDisposed) {
        return;
      }
      AppLogger.recordError(e, st, context: 'session_room_initial_load');
      state = state.copyWith(
        isLoading: false,
        errorMessage: 'Could not load session. Please try again.',
      );
    }
  }

  Future<void> _refreshSupplementaryOthersData(SessionModel session) async {
    final shouldFetchTransfers =
        session.eventId == null && session.status == SessionStatus.finalized;
    final shouldFetchPayers =
        session.category.isOther ||
        session.status == SessionStatus.reviewing ||
        session.status == SessionStatus.finalized;

    if (shouldFetchTransfers) {
      try {
        final tList = await ref
            .read(othersRepositoryProvider)
            .fetchSessionTransfers(sessionId);
        if (!_isDisposed) {
          state = state.copyWith(transfers: tList);
        }
      } on Object {
        // Keep existing transfers on transient error
      }
    }
    if (shouldFetchPayers) {
      try {
        final pList = await ref
            .read(othersRepositoryProvider)
            .fetchSessionPayers(sessionId);
        if (!_isDisposed) {
          state = state.copyWith(payers: pList);
        }
      } on Object {
        // Keep existing payers on transient error
      }
    }
  }

  /// Section 9: Filtered INSERT/UPDATE + unfiltered DELETE invalidation signals
  /// debounced by 150ms, always refetching authoritative state through RLS.
  void _subscribeRealtime() {
    final sessionFilter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'session_id',
      value: sessionId,
    );
    final sessionIdFilter = PostgresChangeFilter(
      type: PostgresChangeFilterType.eq,
      column: 'id',
      value: sessionId,
    );

    _channel = supabaseClient
        .channel('session_$sessionId')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'item_claims',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'item_claims',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'item_claims',
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'session_participants',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'session_participants',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'session_participants',
          callback: (_) {
            _sawParticipantDelete = true;
            _onInvalidationSignal();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'sessions',
          filter: sessionIdFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'sessions',
          callback: (_) {
            _sawParticipantDelete = false;
            _onInvalidationSignal();
          },
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'participant_settlements',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'participant_settlements',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'participant_settlements',
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'session_payers',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'session_payers',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'session_payers',
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'session_transfers',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'session_transfers',
          filter: sessionFilter,
          callback: (_) => _onInvalidationSignal(),
        )
        .onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'session_transfers',
          callback: (_) => _onInvalidationSignal(),
        );

    _channel?.subscribe((status, [error]) {
      if (_isDisposed) {
        return;
      }
      if (status == RealtimeSubscribeStatus.subscribed) {
        state = state.copyWith(connectionStatus: RealtimeConnectionStatus.live);
        if (_hadDisconnect) {
          _hadDisconnect = false;
          unawaited(_reReadThroughRLS());
        }
      } else if (status == RealtimeSubscribeStatus.timedOut ||
          status == RealtimeSubscribeStatus.closed) {
        _hadDisconnect = true;
        state = state.copyWith(
          connectionStatus: RealtimeConnectionStatus.reconnecting,
        );
      }
    });
  }

  void _onInvalidationSignal() {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 150), () {
      if (!_isDisposed) {
        unawaited(_reReadThroughRLS());
      }
    });
  }

  List<ClaimModel> _applyLocalClaimOverlay(
    List<ClaimModel> baseClaims,
    String? participantId, {
    int? fetchStartEpoch,
  }) {
    if (participantId == null || _localClaimIntents.isEmpty) {
      return baseClaims;
    }
    final result = List<ClaimModel>.from(baseClaims);
    for (final entry in _localClaimIntents.entries) {
      final itemId = entry.key;
      final intent = entry.value;
      final shouldOverlay =
          fetchStartEpoch == null ||
          intent.inFlight ||
          intent.epoch > fetchStartEpoch;
      if (!shouldOverlay) {
        continue;
      }
      // Replace ONLY the caller's own claim for this item; preserve all other
      // participants' claims on the same dish.
      result.removeWhere(
        (c) => c.itemId == itemId && c.participantId == participantId,
      );
      if (intent.desiredClaimed) {
        result.add(
          ClaimModel(
            id: 'optimistic_${itemId}_$participantId',
            sessionId: sessionId,
            itemId: itemId,
            participantId: participantId,
            source: ClaimSource.self,
          ),
        );
      }
    }
    return result;
  }

  /// Single-flight, parallel, epoch-fenced RLS reconciliation.
  /// Any overlapping invalidation sets [_rlsResyncNeeded] so at most one
  /// follow-up read runs after the active fetch finishes. Any local claim
  /// intent still in flight or committed after the snapshot started is preserved
  /// as an overlay so a stale snapshot never reverts or flickers user taps.
  Future<void> _reReadThroughRLS() async {
    if (_rlsFetchInFlight) {
      _rlsResyncNeeded = true;
      return;
    }
    do {
      _rlsFetchInFlight = true;
      _rlsResyncNeeded = false;
      final fetchStartEpoch = _mutationEpoch;
      final fetchSeq = ++_rlsFetchSeq;

      try {
        final results = await Future.wait<Object>([
          sessionRepository.fetchSession(sessionId),
          sessionRepository.fetchParticipants(sessionId),
          sessionRepository.fetchClaims(sessionId),
          sessionRepository.fetchSettlements(sessionId),
        ]);
        final session = results[0] as SessionModel;
        final participants = results[1] as List<ParticipantModel>;
        final claims = results[2] as List<ClaimModel>;
        final settlements = results[3] as List<SettlementModel>;

        if (_isDisposed || fetchSeq < _latestAppliedFetchSeq) {
          return;
        }
        _latestAppliedFetchSeq = fetchSeq;

        final removed = _isUserRemoved(participants);
        if (!removed) {
          _sawParticipantDelete = false;
        }
        final currentId = removed
            ? null
            : _resolveCurrentParticipantId(participants);

        // Overlay intents still in flight or committed after this snapshot started.
        final mergedClaims = _applyLocalClaimOverlay(
          claims,
          currentId,
          fetchStartEpoch: fetchStartEpoch,
        );

        // Prune settled intents strictly captured by this snapshot, and trigger
        // one clean follow-up fetch if newer settled intents committed mid-flight.
        var needsFollowUpResync = false;
        final toRemove = <String>[];
        for (final entry in _localClaimIntents.entries) {
          final intent = entry.value;
          if (!intent.inFlight) {
            if (intent.epoch <= fetchStartEpoch) {
              toRemove.add(entry.key);
            } else {
              needsFollowUpResync = true;
            }
          }
        }
        toRemove.forEach(_localClaimIntents.remove);
        if (needsFollowUpResync) {
          _rlsResyncNeeded = true;
        }

        state = state.copyWith(
          session: session,
          participants: participants,
          claims: mergedClaims,
          settlements: settlements,
          currentParticipantId: currentId,
          isRemovedFromSession: removed,
          connectionStatus: RealtimeConnectionStatus.live,
        );
        await _refreshSupplementaryOthersData(session);
        _cancelNotificationIfConfirmedPaid();
      } on Failure catch (f) {
        _rlsResyncNeeded = false;
        if (_isDisposed) {
          return;
        }
        if (f.code == 'session_not_found' && state.session != null) {
          final removedByHost = _sawParticipantDelete && !state.isHost;
          _sawParticipantDelete = false;
          state = state.copyWith(
            isRemovedFromSession: removedByHost,
            isDeletedByHost: !removedByHost,
            connectionStatus: RealtimeConnectionStatus.live,
          );
          return;
        }
        // If membership was revoked by removal/cancel, verify cleanly without crashing.
        final hadSession = state.session != null;
        if (hadSession && !state.isCancelled) {
          state = state.copyWith(
            connectionStatus: RealtimeConnectionStatus.offline,
          );
        }
      } on Exception {
        _rlsResyncNeeded = false;
        if (_isDisposed) {
          return;
        }
        state = state.copyWith(
          connectionStatus: RealtimeConnectionStatus.offline,
        );
      } finally {
        _rlsFetchInFlight = false;
      }
    } while (_rlsResyncNeeded && !_isDisposed);
  }

  void _cancelNotificationIfConfirmedPaid() {
    if (!state.isHost && state.currentSettlement?.payStatus == PayStatus.paid) {
      unawaited(
        ref.read(paymentAssistServiceProvider).cancelForSession(sessionId),
      );
    }
  }

  /// Section 9.5: Resync full authoritative room state when app returns to foreground.
  void onAppResumed() {
    if (!_isDisposed) {
      unawaited(_reReadThroughRLS());
    }
  }

  void setInitialInvite(SessionInviteModel invite) {
    if (invite.sessionId == sessionId && state.activeInvite == null) {
      state = state.copyWith(activeInvite: invite);
    }
  }

  /// Ensures a valid 256-bit invite token exists (caching in memory per room session).
  /// Passing [revokePrevious] rotates the token on the server and invalidates old QR links.
  Future<SessionInviteModel?> ensureInvite({
    bool revokePrevious = false,
  }) async {
    if (!revokePrevious && state.activeInvite != null) {
      final expires = state.activeInvite!.expiresAt;
      if (expires.isAfter(
        DateTime.now().toUtc().add(const Duration(minutes: 5)),
      )) {
        return state.activeInvite;
      }
    }
    if (state.isInviteLoading) {
      return state.activeInvite;
    }

    state = state.copyWith(isInviteLoading: true, errorMessage: null);
    try {
      final invite = await sessionRepository.createInvite(
        sessionId,
        revokePrevious: revokePrevious,
        idempotencyKey: _uuid.v4(),
      );
      if (_isDisposed) {
        return null;
      }
      state = state.copyWith(activeInvite: invite, isInviteLoading: false);
      return invite;
    } on Failure catch (f) {
      if (_isDisposed) {
        return null;
      }
      state = state.copyWith(isInviteLoading: false, errorMessage: f.message);
      return null;
    } on Object catch (e, st) {
      if (_isDisposed) {
        return null;
      }
      AppLogger.recordError(e, st, context: 'session_room_create_invite');
      state = state.copyWith(
        isInviteLoading: false,
        errorMessage: 'Could not create invite link. Please try again.',
      );
      return null;
    }
  }

  /// Optimistic Claim Toggle with per-item intent coalescing and epoch fencing:
  /// Rapid taps across multiple items execute concurrently with isolated
  /// rollback, while rapid tap-then-undo on the same item updates the desired
  /// state in 0ms and converges cleanly through a single per-item worker.
  Future<void> toggleClaim(String itemId) {
    final participantId = state.currentParticipantId;
    if (participantId == null) {
      return Future<void>.value();
    }
    if (state.session?.status != SessionStatus.active) {
      state = state.copyWith(
        errorMessage: 'This room is no longer accepting item changes.',
      );
      return Future<void>.value();
    }
    if (state.isSelectionCompleted) {
      state = state.copyWith(errorMessage: 'Your selection is locked.');
      return Future<void>.value();
    }

    final existingClaim = state.claims.cast<ClaimModel?>().firstWhere(
      (c) => c?.itemId == itemId && c?.participantId == participantId,
      orElse: () => null,
    );
    final currentlyClaimed = existingClaim != null;
    if (currentlyClaimed && existingClaim.source == ClaimSource.hostAssigned) {
      // SECURITY: Participants cannot unclaim host-assigned items/tickets/routes.
      state = state.copyWith(
        errorMessage:
            'This item was assigned by the host and cannot be removed.',
      );
      return Future<void>.value();
    }
    final nextDesired = !currentlyClaimed;
    final epoch = ++_mutationEpoch;

    final existing = _localClaimIntents[itemId];
    if (existing != null) {
      existing
        ..desiredClaimed = nextDesired
        ..epoch = epoch;
    } else {
      _localClaimIntents[itemId] = _LocalClaimIntent(
        desiredClaimed: nextDesired,
        rollbackClaimed: currentlyClaimed,
        epoch: epoch,
        inFlight: false,
      );
    }

    final nextClaims = _applyLocalClaimOverlay(state.claims, participantId);
    final updatedPending = <String>{...state.pendingItemIds, itemId};
    state = state.copyWith(
      claims: nextClaims,
      pendingItemIds: updatedPending,
      errorMessage: null,
    );

    final existingWorker = _itemWorkers[itemId];
    if (existingWorker != null) {
      return existingWorker;
    }
    final worker = _drainItemClaimWorker(itemId, participantId);
    _itemWorkers[itemId] = worker;
    return worker;
  }

  /// Atomically aligns the caller's self-claimed `leg` items to [targetLegItemIds].
  ///
  /// Uses the existing per-item intent coalescing workers so rapid stop-range
  /// changes never race, and strictly skips `host_assigned` claims on unclaim.
  Future<void> applyRideLegSelection(Set<String> targetLegItemIds) async {
    final activeSession = state.session;
    final participantId = state.currentParticipantId;
    if (activeSession == null ||
        participantId == null ||
        activeSession.status != SessionStatus.active ||
        state.isSelectionCompleted) {
      return;
    }

    final futures = <Future<void>>[];
    for (final item in activeSession.items) {
      if (item.itemKind != BillItemKind.leg) {
        continue;
      }
      final existingClaim = state.claims.cast<ClaimModel?>().firstWhere(
        (c) => c?.itemId == item.id && c?.participantId == participantId,
        orElse: () => null,
      );
      final currentlyClaimed = existingClaim != null;
      final shouldClaim = targetLegItemIds.contains(item.id);
      if (shouldClaim == currentlyClaimed) {
        continue;
      }
      if (!shouldClaim &&
          existingClaim != null &&
          existingClaim.source == ClaimSource.hostAssigned) {
        // SECURITY: Participants must never remove host-assigned claims.
        continue;
      }
      futures.add(toggleClaim(item.id));
    }
    if (futures.isNotEmpty) {
      await Future.wait(futures);
    }
  }

  Future<void> _drainItemClaimWorker(
    String itemId,
    String participantId,
  ) async {
    try {
      while (!_isDisposed) {
        final intent = _localClaimIntents[itemId];
        if (intent == null) {
          break;
        }
        final targetClaimed = intent.desiredClaimed;
        intent.inFlight = true;

        if (targetClaimed) {
          await sessionRepository.claimItem(
            sessionId: sessionId,
            itemId: itemId,
            participantId: participantId,
          );
        } else {
          await sessionRepository.unclaimItem(
            sessionId: sessionId,
            itemId: itemId,
            participantId: participantId,
          );
        }

        if (_isDisposed) {
          return;
        }

        final latest = _localClaimIntents[itemId];
        if (latest == null) {
          break;
        }
        latest.rollbackClaimed = targetClaimed;

        if (latest.desiredClaimed != targetClaimed) {
          // User tapped again while this request was in flight; converge immediately.
          continue;
        }

        latest
          ..epoch = ++_mutationEpoch
          ..inFlight = false;
        break;
      }

      if (!_isDisposed) {
        state = state.copyWith(
          pendingItemIds: <String>{...state.pendingItemIds}..remove(itemId),
        );
        // Safety fallback when Realtime is degraded so peers converge promptly.
        if (state.connectionStatus != RealtimeConnectionStatus.live) {
          _onInvalidationSignal();
        }
      }
    } on Object catch (e) {
      if (_isDisposed) {
        return;
      }
      final intent = _localClaimIntents.remove(itemId);
      final rollbackClaimed = intent?.rollbackClaimed ?? false;

      // Roll back ONLY this caller's claim on this item without touching other
      // items or other participants' claims on the same item.
      final rolledBack = state.claims
          .where(
            (c) => !(c.itemId == itemId && c.participantId == participantId),
          )
          .toList();
      if (rollbackClaimed) {
        rolledBack.add(
          ClaimModel(
            id: 'rollback_${itemId}_$participantId',
            sessionId: sessionId,
            itemId: itemId,
            participantId: participantId,
            source: ClaimSource.self,
          ),
        );
      }

      final errorText = e is Failure
          ? (e.code == 'network_error' || e.code == 'timeout'
                ? 'Could not reach server. Check your connection and try again.'
                : e.message)
          : (state.connectionStatus == RealtimeConnectionStatus.offline
                ? 'You are offline. Changes could not be saved.'
                : 'Selection is locked or room has advanced.');

      state = state.copyWith(
        claims: rolledBack,
        pendingItemIds: <String>{...state.pendingItemIds}..remove(itemId),
        errorMessage: errorText,
      );
      _onInvalidationSignal();
    } finally {
      unawaited(_itemWorkers.remove(itemId));
    }
  }

  Future<void> _drainInFlightClaimMutations() async {
    var guard = 0;
    while (_itemWorkers.isNotEmpty && !_isDisposed && guard < 10) {
      guard++;
      await Future.wait<void>(_itemWorkers.values.toList());
    }
  }

  Future<void> completeSelection() async {
    if (state.isMutatingRoom || state.isSelectionCompleted) {
      return;
    }
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    try {
      await _drainInFlightClaimMutations();
      if (_isDisposed) {
        return;
      }
      await sessionRepository.completeMySelection(sessionId);
      await _reReadThroughRLS();
      if (!_isDisposed) {
        ref.invalidate(activeSessionsProvider);
      }
    } on Failure catch (f) {
      if (!_isDisposed) {
        state = state.copyWith(errorMessage: f.message);
      }
    } on Object catch (e, st) {
      if (!_isDisposed) {
        AppLogger.recordError(
          e,
          st,
          context: 'session_room_complete_selection',
        );
        state = state.copyWith(
          errorMessage: 'Could not complete selection. Please try again.',
        );
      }
    } finally {
      if (!_isDisposed) {
        state = state.copyWith(isMutatingRoom: false);
      }
    }
  }

  /// Host force lock room -> reviewing (STANDARDS.md Section 3.3).
  Future<void> lockRoom() async {
    if (state.isMutatingRoom) {
      return;
    }
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    try {
      final updated = await sessionRepository.lockRoom(sessionId);
      if (!_isDisposed) {
        state = state.copyWith(session: updated);
      }
      await _reReadThroughRLS();
      if (!_isDisposed) {
        ref.invalidate(activeSessionsProvider);
      }
    } on Failure catch (f) {
      if (!_isDisposed) {
        state = state.copyWith(errorMessage: f.message);
      }
    } on Object catch (e, st) {
      if (!_isDisposed) {
        AppLogger.recordError(e, st, context: 'session_room_lock');
        state = state.copyWith(
          errorMessage: 'Could not lock room. Please try again.',
        );
      }
    } finally {
      if (!_isDisposed) {
        state = state.copyWith(isMutatingRoom: false);
      }
    }
  }

  /// Host reopen room before finalization (STANDARDS.md Section 3.3).
  Future<void> reopenRoom() async {
    if (state.isMutatingRoom) {
      return;
    }
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    try {
      final updated = await sessionRepository.reopenRoom(sessionId);
      if (!_isDisposed) {
        state = state.copyWith(session: updated);
      }
      await _reReadThroughRLS();
      if (!_isDisposed) {
        ref.invalidate(activeSessionsProvider);
      }
    } on Failure catch (f) {
      if (!_isDisposed) {
        state = state.copyWith(errorMessage: f.message);
      }
    } on Object catch (e, st) {
      if (!_isDisposed) {
        AppLogger.recordError(e, st, context: 'session_room_reopen');
        state = state.copyWith(
          errorMessage: 'Could not reopen room. Please try again.',
        );
      }
    } finally {
      if (!_isDisposed) {
        state = state.copyWith(isMutatingRoom: false);
      }
    }
  }

  /// Non-host participant leaves an active split and releases their claims.
  Future<bool> leaveRoom() async {
    if (state.isMutatingRoom) {
      return false;
    }
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    try {
      await sessionRepository.leaveSession(sessionId);
      if (!_isDisposed) {
        ref.invalidate(activeSessionsProvider);
      }
      return true;
    } on Failure catch (f) {
      if (!_isDisposed) {
        state = state.copyWith(isMutatingRoom: false, errorMessage: f.message);
      }
      return false;
    } on Object catch (e, st) {
      if (!_isDisposed) {
        AppLogger.recordError(e, st, context: 'session_room_leave');
        state = state.copyWith(
          isMutatingRoom: false,
          errorMessage: 'Could not leave split. Please try again.',
        );
      }
      return false;
    }
  }

  /// Host removes a non-host participant from an active split.
  Future<bool> removeParticipant(String participantId) async {
    if (state.isMutatingRoom) {
      return false;
    }
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    try {
      await sessionRepository.removeParticipant(
        sessionId: sessionId,
        participantId: participantId,
      );
      await _reReadThroughRLS();
      if (!_isDisposed) {
        ref.invalidate(activeSessionsProvider);
      }
      return true;
    } on Failure catch (f) {
      if (!_isDisposed) {
        state = state.copyWith(errorMessage: f.message);
      }
      return false;
    } on Object catch (e, st) {
      if (!_isDisposed) {
        AppLogger.recordError(
          e,
          st,
          context: 'session_room_remove_participant',
        );
        state = state.copyWith(
          errorMessage: 'Could not remove participant. Please try again.',
        );
      }
      return false;
    } finally {
      if (!_isDisposed) {
        state = state.copyWith(isMutatingRoom: false);
      }
    }
  }

  /// Host cancels the split and revokes all active invite links.
  Future<bool> cancelRoom() async {
    if (state.isMutatingRoom) {
      return false;
    }
    state = state.copyWith(isMutatingRoom: true, errorMessage: null);
    try {
      final cancelled = await sessionRepository.cancelSession(sessionId);
      if (!_isDisposed) {
        state = state.copyWith(
          session: cancelled,
          activeInvite: null,
          isMutatingRoom: false,
        );
        ref
          ..invalidate(activeSessionsProvider)
          ..invalidate(hostDraftSessionsProvider);
      }
      return true;
    } on Failure catch (f) {
      if (!_isDisposed) {
        state = state.copyWith(isMutatingRoom: false, errorMessage: f.message);
      }
      return false;
    } on Object catch (e, st) {
      if (!_isDisposed) {
        AppLogger.recordError(e, st, context: 'session_room_cancel');
        state = state.copyWith(
          isMutatingRoom: false,
          errorMessage: 'Could not cancel split. Please try again.',
        );
      }
      return false;
    }
  }

  void clearError() {
    if (state.errorMessage != null) {
      state = state.copyWith(errorMessage: null);
    }
  }

  Future<void> refresh() async {
    if (state.session != null) {
      await _reReadThroughRLS();
      return;
    }
    await _fetchInitialData();
  }
}

// Riverpod 3 internal family builder type is not publicly exported.
// ignore: specify_nonobvious_property_types
final _sessionRoomFamily = NotifierProvider.autoDispose
    .family<SessionRoomNotifier, SessionRoomState, String>(
      SessionRoomNotifier.new,
    );

NotifierProvider<SessionRoomNotifier, SessionRoomState> sessionRoomProvider(
  String sessionId,
) => _sessionRoomFamily(sessionId);
