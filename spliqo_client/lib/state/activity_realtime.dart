import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/data/datasources/supabase_client_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Allows widget tests to disable live Supabase Realtime sockets without
/// altering production behavior.
final Provider<bool> activityRealtimeEnabledProvider = Provider<bool>(
  (ref) => true,
);

/// Reads [supabaseClientProvider] safely so widget tests without an initialized
/// Supabase singleton degrade cleanly without throwing.
SupabaseClient? tryReadActivitySupabaseClient(WidgetRef ref) {
  try {
    if (!ref.read(activityRealtimeEnabledProvider)) {
      return null;
    }
    return ref.read(supabaseClientProvider);
  } on Object {
    return null;
  }
}

/// Scoped Supabase Realtime invalidation watcher for the Activity tab.
///
/// Follows STANDARDS.md §9:
/// - Treats `postgres_changes` strictly as invalidation hints, never state.
/// - Debounces burst events (150 ms) before invoking onRefresh.
/// - Coalesces overlapping refreshes so stale fetches cannot overwrite new state.
/// - Resyncs on app resume and after reconnect.
/// - Always unsubscribes and removes the channel on [dispose].
class ActivityRealtimeWatcher with WidgetsBindingObserver {
  new({
    required this._client,
    required this._onRefresh,
    this.debounceDuration = const Duration(milliseconds: 150),
  });

  final SupabaseClient? _client;
  final Future<void> Function() _onRefresh;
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

    final channel = client.channel('activity_tab_live')
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'sessions',
        callback: (_) => scheduleRefresh(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'session_participants',
        callback: (_) => scheduleRefresh(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'participant_settlements',
        callback: (_) => scheduleRefresh(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'session_transfers',
        callback: (_) => scheduleRefresh(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'recurring_templates',
        callback: (_) => scheduleRefresh(),
      )
      ..onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'recurring_members',
        callback: (_) => scheduleRefresh(),
      );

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

  /// Debounces bursts and coalesces overlapping authoritative refetches.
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
      // Realtime hints are best-effort; callers handle error states.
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
