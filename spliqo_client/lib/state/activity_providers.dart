import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/data/repositories/activity_repository.dart';
import 'package:spliqo/domain/models/activity_models.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';

final Provider<ActivityRepository> activityRepositoryProvider =
    Provider<ActivityRepository>((ref) {
      return ActivityRepository(apiClient: ref.watch(apiClientProvider));
    });

/// Consolidated Action overview keyed to authenticated user ID.
final FutureProvider<ActivityOverviewModel> activityOverviewProvider =
    FutureProvider<ActivityOverviewModel>((ref) async {
      // SECURITY: Key cache to authenticated user ID so account switches never
      // surface stale cross-account data.
      ref.watch(authNotifierProvider.select((s) => s.user?.id));
      return await ref.watch(activityRepositoryProvider).fetchOverview();
    });

@immutable
class ActivityHistoryState {
  const new({
    this.statusFilter = ActivityFilterStatus.all,
    this.categoryFilter = ActivityFilterCategory.all,
    this.items = const <ActivitySessionItem>[],
    this.nextCursor,
    this.hasMore = false,
    this.hasLoaded = false,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.errorMessage,
  });

  final ActivityFilterStatus statusFilter;
  final ActivityFilterCategory categoryFilter;
  final List<ActivitySessionItem> items;
  final String? nextCursor;
  final bool hasMore;
  final bool hasLoaded;
  final bool isLoading;
  final bool isLoadingMore;
  final String? errorMessage;

  bool get hasActiveFilters =>
      statusFilter != ActivityFilterStatus.all ||
      categoryFilter != ActivityFilterCategory.all;

  ActivityHistoryState copyWith({
    ActivityFilterStatus? statusFilter,
    ActivityFilterCategory? categoryFilter,
    List<ActivitySessionItem>? items,
    String? nextCursor,
    bool clearNextCursor = false,
    bool? hasMore,
    bool? hasLoaded,
    bool? isLoading,
    bool? isLoadingMore,
    String? errorMessage,
    bool clearError = false,
  }) {
    return ActivityHistoryState(
      statusFilter: statusFilter ?? this.statusFilter,
      categoryFilter: categoryFilter ?? this.categoryFilter,
      items: items ?? this.items,
      nextCursor: clearNextCursor ? null : (nextCursor ?? this.nextCursor),
      hasMore: hasMore ?? this.hasMore,
      hasLoaded: hasLoaded ?? this.hasLoaded,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

class ActivityHistoryNotifier extends Notifier<ActivityHistoryState> {
  int _requestEpoch = 0;

  @override
  ActivityHistoryState build() {
    // Reset cleanly when the authenticated user changes.
    ref.watch(authNotifierProvider.select((s) => s.user?.id));
    _requestEpoch++;
    return const ActivityHistoryState();
  }

  Future<void> loadInitial() async {
    if (state.hasLoaded || state.isLoading) {
      return;
    }
    await _fetchFirstPage(
      status: state.statusFilter,
      category: state.categoryFilter,
    );
  }

  Future<void> setStatus(ActivityFilterStatus status) async {
    if (state.statusFilter == status && state.hasLoaded) {
      return;
    }
    state = state.copyWith(statusFilter: status, clearError: true);
    await _fetchFirstPage(status: status, category: state.categoryFilter);
  }

  Future<void> setCategory(ActivityFilterCategory category) async {
    if (state.categoryFilter == category && state.hasLoaded) {
      return;
    }
    state = state.copyWith(categoryFilter: category, clearError: true);
    await _fetchFirstPage(status: state.statusFilter, category: category);
  }

  Future<void> clearFilters() async {
    state = state.copyWith(
      statusFilter: ActivityFilterStatus.all,
      categoryFilter: ActivityFilterCategory.all,
      clearError: true,
    );
    await _fetchFirstPage(
      status: ActivityFilterStatus.all,
      category: ActivityFilterCategory.all,
    );
  }

  Future<void> refresh() async {
    await _fetchFirstPage(
      status: state.statusFilter,
      category: state.categoryFilter,
      keepExistingOnLoading: true,
    );
  }

  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (!state.hasMore ||
        cursor == null ||
        cursor.isEmpty ||
        state.isLoadingMore ||
        state.isLoading) {
      return;
    }
    final epoch = _requestEpoch;
    final status = state.statusFilter;
    final category = state.categoryFilter;
    state = state.copyWith(isLoadingMore: true, clearError: true);

    try {
      final page = await ref
          .read(activityRepositoryProvider)
          .fetchHistory(status: status, category: category, cursor: cursor);
      if (epoch != _requestEpoch) {
        return;
      }
      final seen = <String>{for (final item in state.items) item.sessionId};
      final merged = <ActivitySessionItem>[
        ...state.items,
        for (final item in page.items)
          if (seen.add(item.sessionId)) item,
      ];
      state = state.copyWith(
        items: merged,
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        hasMore: page.hasMore,
        isLoadingMore: false,
        hasLoaded: true,
      );
    } on Object {
      if (epoch != _requestEpoch) {
        return;
      }
      state = state.copyWith(
        isLoadingMore: false,
        errorMessage: 'Could not load more splits. Tap to retry.',
      );
    }
  }

  Future<void> _fetchFirstPage({
    required ActivityFilterStatus status,
    required ActivityFilterCategory category,
    bool keepExistingOnLoading = false,
  }) async {
    final epoch = ++_requestEpoch;
    state = state.copyWith(
      isLoading: true,
      isLoadingMore: false,
      clearError: true,
      items: keepExistingOnLoading
          ? state.items
          : const <ActivitySessionItem>[],
      clearNextCursor: !keepExistingOnLoading,
      hasMore: keepExistingOnLoading && state.hasMore,
    );

    try {
      final page = await ref
          .read(activityRepositoryProvider)
          .fetchHistory(status: status, category: category);
      if (epoch != _requestEpoch) {
        return;
      }
      state = state.copyWith(
        items: page.items,
        nextCursor: page.nextCursor,
        clearNextCursor: page.nextCursor == null,
        hasMore: page.hasMore,
        hasLoaded: true,
        isLoading: false,
        clearError: true,
      );
    } on Object {
      if (epoch != _requestEpoch) {
        return;
      }
      state = state.copyWith(
        isLoading: false,
        hasLoaded: true,
        errorMessage: 'Could not load your splits. Pull down or tap retry.',
      );
    }
  }
}

final NotifierProvider<ActivityHistoryNotifier, ActivityHistoryState>
activityHistoryProvider =
    NotifierProvider<ActivityHistoryNotifier, ActivityHistoryState>(
      ActivityHistoryNotifier.new,
    );
