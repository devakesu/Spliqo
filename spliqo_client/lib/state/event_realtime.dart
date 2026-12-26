// DEFERRED: Events & Group Trips is marked Coming Soon and gated behind eventsFeatureEnabledProvider.
import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Allows widget tests to disable live Supabase Realtime sockets cleanly.
final Provider<bool> eventRealtimeEnabledProvider = Provider<bool>(
  (ref) => true,
);

SupabaseClient? tryReadEventSupabaseClient(WidgetRef ref) {
  try {
    if (!ref.read(eventRealtimeEnabledProvider)) {
      return null;
    }
    return ref.read(supabaseClientProvider);
  } on Object {
    return null;
  }
}

/// Scoped Supabase Realtime invalidation watcher for Phase 4 Events screens.
///
/// Follows STANDARDS.md §9:
/// - Treats `postgres_changes` strictly as invalidation hints, never state.
/// - Debounces burst events (150 ms) before invoking `_onRefresh`.
/// - Coalesces overlapping refreshes (`_inFlight` + `_pendingRefresh`).
/// - Resyncs on app resume and after reconnect (`timedOut` / `closed` -> `subscribed`).
/// - Always unsubscribes and removes the channel on [dispose].
class EventRealtimeWatcher with WidgetsBindingObserver {
  new({
    required this._client,
    required this._channelName,
    required this._onRefresh,
    this.eventId,
    this.debounceDuration = const Duration(milliseconds: 150),
  });

  final SupabaseClient? _client;
  final String _channelName;
  final Future<void> Function() _onRefresh;
  final String? eventId;
  final Duration debounceDuration;

  RealtimeChannel? _channel;
  Timer? _debounceTimer;
  bool _isDisposed = false;
  bool _hadDisconnect = false;
  bool _inFlight = false;
  bool _pendingRefresh = false;

  bool get isSubscribed => _channel != null;

  void start() {
    if (_isDisposed || _channel != null) {
      return;
    }
    WidgetsBinding.instance.addObserver(this);
    final client = _client;
    if (client == null) {
      return;
    }

    final eid = eventId;
    final channel = client.channel(_channelName);

    if (eid != null && eid.isNotEmpty) {
      final idFilter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'id',
        value: eid,
      );
      final fkFilter = PostgresChangeFilter(
        type: PostgresChangeFilterType.eq,
        column: 'event_id',
        value: eid,
      );
      channel
        ..onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'events',
          filter: idFilter,
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'events',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'event_members',
          filter: fkFilter,
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'event_members',
          filter: fkFilter,
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'event_members',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'event_settlements',
          filter: fkFilter,
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.update,
          schema: 'public',
          table: 'event_settlements',
          filter: fkFilter,
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.delete,
          schema: 'public',
          table: 'event_settlements',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'sessions',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'session_payers',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'participant_settlements',
          callback: (_) => scheduleRefresh(),
        );
    } else {
      channel
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'events',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'event_members',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'event_settlements',
          callback: (_) => scheduleRefresh(),
        )
        ..onPostgresChanges(
          event: PostgresChangeEvent.all,
          schema: 'public',
          table: 'sessions',
          callback: (_) => scheduleRefresh(),
        );
    }

    _channel = channel;
    channel.subscribe((status, [error]) {
      if (_isDisposed) {
        return;
      }
      if (status == RealtimeSubscribeStatus.subscribed) {
        if (_hadDisconnect) {
          _hadDisconnect = false;
          scheduleRefresh(immediate: true);
        }
      } else if (status == RealtimeSubscribeStatus.timedOut ||
          status == RealtimeSubscribeStatus.closed) {
        _hadDisconnect = true;
      }
    });
  }

  void scheduleRefresh({bool immediate = false}) {
    if (_isDisposed) {
      return;
    }
    _debounceTimer?.cancel();
    if (immediate) {
      unawaited(_runCoalesced());
      return;
    }
    _debounceTimer = Timer(debounceDuration, () {
      if (!_isDisposed) {
        unawaited(_runCoalesced());
      }
    });
  }

  Future<void> _runCoalesced() async {
    if (_isDisposed) {
      return;
    }
    if (_inFlight) {
      _pendingRefresh = true;
      return;
    }
    _inFlight = true;
    try {
      await _onRefresh();
    } on Object {
      // Realtime hints are best-effort; callers handle user-facing error states.
    } finally {
      _inFlight = false;
      if (_pendingRefresh && !_isDisposed) {
        _pendingRefresh = false;
        unawaited(_runCoalesced());
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_isDisposed) {
      scheduleRefresh(immediate: true);
    }
  }

  void dispose() {
    if (_isDisposed) {
      return;
    }
    _isDisposed = true;
    _debounceTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    final channel = _channel;
    _channel = null;
    if (channel != null && _client != null) {
      unawaited(_client.removeChannel(channel));
    }
  }
}
