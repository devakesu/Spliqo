import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/domain/models/activity_models.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/screens/subscription_detail_screen.dart';
import 'package:spliqo/presentation/screens/subscription_variable_cycle_screen.dart';
import 'package:spliqo/presentation/widgets/activity_cards.dart';
import 'package:spliqo/presentation/widgets/combined_overdue_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/travel/travel_invite_accept_sheet.dart';
import 'package:spliqo/state/activity_providers.dart';
import 'package:spliqo/state/activity_realtime.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:uuid/uuid.dart';

/// Unified Activity Tab: finalized Balance Strip, prioritized Action queues,
/// reminders/nudges, upcoming recurring bills, and filterable All Splits ledger.
class ActivityScreen extends ConsumerStatefulWidget {
  const new({super.key});

  @override
  ConsumerState<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends ConsumerState<ActivityScreen>
    with RouteAware, WidgetsBindingObserver {
  int _selectedSegment = 0; // 0 = Action, 1 = All Splits
  String? _openingSessionId;
  String? _confirmingSubMemberKey;
  ModalRoute<void>? _subscribedRoute;
  ActivityRealtimeWatcher? _realtime;

  final GlobalKey _confirmSectionKey = GlobalKey();
  final GlobalKey _youOweSectionKey = GlobalKey();
  final GlobalKey _collectSectionKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _realtime = ActivityRealtimeWatcher(
      client: tryReadActivitySupabaseClient(ref),
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        await _refreshAll();
      },
    )..start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is ModalRoute<void> && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        appRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      appRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    _realtime?.dispose();
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didPopNext() {
    unawaited(_refreshAll());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshAll());
    }
  }

  Future<void> _refreshAll() async {
    if (!mounted) {
      return;
    }
    ref.invalidate(activityOverviewProvider);
    final historyState = ref.read(activityHistoryProvider);
    final futures = <Future<Object?>>[
      ref.read(activityOverviewProvider.future),
    ];
    if (_selectedSegment == 1 || historyState.hasLoaded) {
      futures.add(ref.read(activityHistoryProvider.notifier).refresh());
    }
    try {
      await Future.wait<Object?>(futures);
    } on Object {
      // Providers surface error UI cleanly.
    }
  }

  void _invalidateCrossTabProviders() {
    ref
      ..invalidate(activityOverviewProvider)
      ..invalidate(activeSessionsProvider)
      ..invalidate(hostDraftSessionsProvider)
      ..invalidate(subscriptionsHubProvider);
  }

  void _switchSegment(int index) {
    if (_selectedSegment == index) {
      return;
    }
    setState(() => _selectedSegment = index);
    if (index == 1) {
      unawaited(ref.read(activityHistoryProvider.notifier).loadInitial());
    }
  }

  void _scrollToKey(GlobalKey key) {
    final targetContext = key.currentContext;
    if (targetContext == null) {
      return;
    }
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Scrollable.ensureVisible(
      targetContext,
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: 0.08,
    );
  }

  Future<void> _openSessionItem(ActivitySessionItem item) async {
    if (!item.isHost && !item.myAccepted) {
      final accepted = await TravelInviteAcceptSheet.show(
        context,
        summary: item.toActiveSessionSummary(),
        onAccept: () async {
          await ref
              .read(sessionRepositoryProvider)
              .acceptSessionInvitation(item.sessionId);
          _invalidateCrossTabProviders();
        },
      );
      if (!accepted || !mounted) {
        return;
      }
      await pushSessionDestination(
        context,
        sessionDestinationRoute(
          sessionId: item.sessionId,
          category: item.category,
          status: item.status,
          isHost: false,
        ),
      );
      unawaited(_refreshAll());
      return;
    }

    final needsFullFetch =
        item.isHost &&
        (item.status == SessionStatus.draft ||
            (item.status == SessionStatus.active && item.category.isTravel)) &&
        !item.category.isSubscription;

    if (needsFullFetch) {
      if (_openingSessionId != null) {
        return;
      }
      setState(() => _openingSessionId = item.sessionId);
      try {
        final full = await ref
            .read(sessionRepositoryProvider)
            .fetchSession(item.sessionId);
        if (!mounted) {
          return;
        }
        setState(() => _openingSessionId = null);
        await pushSessionDestination(
          context,
          sessionDestinationRoute(
            sessionId: full.id,
            category: full.category,
            status: full.status,
            isHost: true,
            initialSession: full,
          ),
        );
        unawaited(_refreshAll());
      } on Object {
        if (!mounted) {
          return;
        }
        setState(() => _openingSessionId = null);
        SpliqoToast.error(context, AppStrings.draftSplitsResumeError);
      }
      return;
    }

    await pushSessionDestination(
      context,
      sessionDestinationRoute(
        sessionId: item.sessionId,
        category: item.category,
        status: item.status,
        isHost: item.isHost,
      ),
    );
    unawaited(_refreshAll());
  }

  Future<void> _openTransfer(ActivityTransferItem tr) async {
    await pushSessionDestination(
      context,
      sessionDestinationRoute(
        sessionId: tr.sessionId,
        category: tr.sessionCategory,
        status: SessionStatus.finalized,
        isHost: false,
      ),
    );
    unawaited(_refreshAll());
  }

  Future<void> _openVariableBill(SubscriptionCycleSummary draft) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(
        AppRoutes.subscriptionVariableCyclePath(draft.sessionId),
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              SubscriptionVariableCycleScreen(sessionId: draft.sessionId),
        ),
      );
    }
    _invalidateCrossTabProviders();
    unawaited(_refreshAll());
  }

  Future<void> _openUpcomingSubscription(
    ActivityUpcomingSubscriptionItem item,
  ) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(AppRoutes.subscriptionDetailPath(item.templateId));
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SubscriptionDetailScreen(templateId: item.templateId),
        ),
      );
    }
    unawaited(_refreshAll());
  }

  Future<void> _openOverdueBundle(OverdueHostBundle bundle) async {
    final done = await CombinedOverdueSheet.show(context, bundle: bundle);
    if (done == true && mounted) {
      _invalidateCrossTabProviders();
      unawaited(_refreshAll());
    }
  }

  Future<void> _confirmSubscriptionBatch(HostPendingMemberBundle bundle) async {
    final key = bundle.memberUserId ?? bundle.memberDisplayName;
    if (_confirmingSubMemberKey != null) {
      return;
    }
    setState(() => _confirmingSubMemberKey = key);
    try {
      await ref
          .read(subscriptionRepositoryProvider)
          .confirmCombinedPayments(
            action: 'confirm_paid',
            items: bundle.cycles,
            idempotencyKey: const Uuid().v4(),
          );
      if (!mounted) {
        return;
      }
      _invalidateCrossTabProviders();
      unawaited(_refreshAll());
      final count = bundle.cycles.length;
      SpliqoToast.success(
        context,
        'Confirmed $count payment${count == 1 ? '' : 's'} from ${bundle.memberDisplayName}.',
      );
    } on Object {
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not confirm payments. Please try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _confirmingSubMemberKey = null);
      }
    }
  }

  void _goToHome() {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      router.go(AppRoutes.home);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final overviewAsync = ref.watch(activityOverviewProvider);
    final actionCount = overviewAsync.asData?.value.actionCount ?? 0;

    return Scaffold(
      appBar: const SpliqoTabHeader(
        title: AppStrings.activityTitle,
        subtitle: AppStrings.activitySubtitle,
      ),
      body: Column(
        children: [
          if (overviewAsync.isLoading && overviewAsync.hasValue)
            LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: colors.infoSoftBg,
              color: colors.infoFg,
            ),
          Expanded(
            child: RefreshIndicator(
              color: colors.infoFg,
              backgroundColor: colors.surface,
              onRefresh: _refreshAll,
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    maxWidth: AppLayout.maxContentWidth,
                  ),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(
                      AppLayout.tabHorizontalPadding,
                      AppSpacing.md,
                      AppLayout.tabHorizontalPadding,
                      112,
                    ),
                    children: [
                      ActivitySegmentSwitch(
                        selectedIndex: _selectedSegment,
                        actionCount: actionCount,
                        onChanged: _switchSegment,
                      ),
                      const SizedBox(height: AppSpacing.md + 2),
                      if (_selectedSegment == 0)
                        _buildActionView(overviewAsync)
                      else
                        _buildHistoryView(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionView(AsyncValue<ActivityOverviewModel> overviewAsync) {
    final colors = AppSemanticColors.of(context);
    return overviewAsync.when(
      skipLoadingOnRefresh: true,
      skipLoadingOnReload: true,
      loading: () => const ActivityLoadingSkeleton(),
      error: (_, _) => ActivityEmptyCard(
        icon: Icons.cloud_off_rounded,
        iconBg: colors.surface,
        iconFg: colors.errorFg,
        title: AppStrings.activityLoadError,
        subtitle: 'Check your connection and try again.',
        actionLabel: 'Retry',
        actionIcon: Icons.refresh_rounded,
        isError: true,
        onAction: () => ref.invalidate(activityOverviewProvider),
      ),
      data: _buildActionContent,
    );
  }

  Widget _buildActionContent(ActivityOverviewModel overview) {
    final colors = AppSemanticColors.of(context);

    if (overview.isBrandNewEmpty) {
      return ActivityEmptyCard(
        icon: Icons.history_rounded,
        iconBg: colors.infoSoftBg,
        iconFg: colors.infoFg,
        title: AppStrings.activityEmptyTitle,
        subtitle: AppStrings.activityEmptySubtitle,
        actionLabel: AppStrings.activityStartSplitCTA,
        actionIcon: Icons.add_rounded,
        onAction: _goToHome,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ActivityBalanceStrip(
          balances: overview.balances,
          onTapYouOwe: () {
            if (overview.hasYouOweSection) {
              _scrollToKey(_youOweSectionKey);
            } else {
              _switchSegment(1);
              unawaited(
                ref
                    .read(activityHistoryProvider.notifier)
                    .setStatus(ActivityFilterStatus.unpaid),
              );
            }
          },
          onTapToCollect: () {
            if (overview.hasConfirmSection) {
              _scrollToKey(_confirmSectionKey);
            } else if (overview.hasWaitingToCollectSection) {
              _scrollToKey(_collectSectionKey);
            } else {
              _switchSegment(1);
            }
          },
        ),
        if (!overview.hasActionableItems) ...[
          const SizedBox(height: AppSpacing.lg),
          ActivityEmptyCard(
            icon: Icons.verified_rounded,
            iconBg: colors.successBadgeBg,
            iconFg: colors.successFg,
            title: AppStrings.activityAllCaughtUpTitle,
            subtitle: AppStrings.activityAllCaughtUpSubtitle,
            actionLabel: AppStrings.activityBrowseHistoryCTA,
            actionIcon: Icons.receipt_long_rounded,
            onAction: () => _switchSegment(1),
          ),
        ],
        if (overview.hasConfirmSection) ...[
          SizedBox(key: _confirmSectionKey, height: AppSpacing.lg),
          ActivitySectionHeader(
            icon: Icons.verified_user_rounded,
            iconBg: colors.warningSoftBg,
            iconFg: colors.warningFg,
            title: AppStrings.activitySectionConfirmPayments,
            trailingText:
                '${overview.hostPendingSubscriptions.length + overview.pendingConfirmationsSessions.length + overview.pendingConfirmationsTransfers.length}',
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          ..._spacedItems([
            for (final bundle in overview.hostPendingSubscriptions)
              ActivityHostPendingSubCard(
                key: ValueKey(
                  'activity_sub_confirm_${bundle.memberUserId ?? bundle.memberDisplayName}',
                ),
                bundle: bundle,
                isBusy:
                    _confirmingSubMemberKey ==
                    (bundle.memberUserId ?? bundle.memberDisplayName),
                onConfirmAll: () =>
                    unawaited(_confirmSubscriptionBatch(bundle)),
              ),
            for (final item in overview.pendingConfirmationsSessions)
              ActivitySessionCard(
                key: ValueKey('activity_confirm_session_${item.sessionId}'),
                item: item,
                isLoading: _openingSessionId == item.sessionId,
                onTap: () => unawaited(_openSessionItem(item)),
              ),
            for (final tr in overview.pendingConfirmationsTransfers)
              ActivityTransferCard(
                key: ValueKey('activity_confirm_transfer_${tr.transferId}'),
                transfer: tr,
                onTap: () => unawaited(_openTransfer(tr)),
              ),
          ]),
        ],
        if (overview.hasInvitesAndBillsSection) ...[
          const SizedBox(height: AppSpacing.lg),
          ActivitySectionHeader(
            icon: Icons.notifications_active_rounded,
            iconBg: colors.infoSoftBg,
            iconFg: colors.infoFg,
            title: AppStrings.activitySectionInvitesAndBills,
            trailingText:
                '${overview.unacceptedInvites.length + overview.pendingVariableBills.length + overview.hostReviewingSessions.length}',
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          ..._spacedItems([
            for (final invite in overview.unacceptedInvites)
              ActivitySessionCard(
                key: ValueKey('activity_invite_${invite.sessionId}'),
                item: invite,
                isLoading: _openingSessionId == invite.sessionId,
                onTap: () => unawaited(_openSessionItem(invite)),
              ),
            for (final draft in overview.pendingVariableBills)
              ActivityVariableBillCard(
                key: ValueKey('activity_variable_bill_${draft.sessionId}'),
                draft: draft,
                onTap: () => unawaited(_openVariableBill(draft)),
              ),
            for (final review in overview.hostReviewingSessions)
              ActivitySessionCard(
                key: ValueKey('activity_review_${review.sessionId}'),
                item: review,
                isLoading: _openingSessionId == review.sessionId,
                onTap: () => unawaited(_openSessionItem(review)),
              ),
          ]),
        ],
        if (overview.hasYouOweSection) ...[
          SizedBox(key: _youOweSectionKey, height: AppSpacing.lg),
          ActivitySectionHeader(
            icon: Icons.north_east_rounded,
            iconBg: colors.warningSoftBg,
            iconFg: colors.warningFg,
            title: AppStrings.activitySectionYouOwe,
            trailingText:
                '${overview.overdueSubscriptions.length + overview.payLaterSessions.length + overview.unpaidSessions.length + overview.outgoingTransfers.length + overview.awaitingConfirmationSessions.length}',
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          ..._spacedItems([
            for (final bundle in overview.overdueSubscriptions)
              ActivityOverdueBundleCard(
                key: ValueKey('activity_overdue_bundle_${bundle.hostId}'),
                bundle: bundle,
                nudgesBySessionId: overview.overdueSubscriptionNudges,
                onPayAll: () => unawaited(_openOverdueBundle(bundle)),
              ),
            for (final item in overview.payLaterSessions)
              ActivitySessionCard(
                key: ValueKey('activity_pay_later_${item.sessionId}'),
                item: item,
                isLoading: _openingSessionId == item.sessionId,
                onTap: () => unawaited(_openSessionItem(item)),
              ),
            for (final item in overview.unpaidSessions)
              ActivitySessionCard(
                key: ValueKey('activity_unpaid_${item.sessionId}'),
                item: item,
                isLoading: _openingSessionId == item.sessionId,
                onTap: () => unawaited(_openSessionItem(item)),
              ),
            for (final tr in overview.outgoingTransfers)
              ActivityTransferCard(
                key: ValueKey('activity_outgoing_transfer_${tr.transferId}'),
                transfer: tr,
                onTap: () => unawaited(_openTransfer(tr)),
              ),
            for (final item in overview.awaitingConfirmationSessions)
              ActivitySessionCard(
                key: ValueKey('activity_awaiting_${item.sessionId}'),
                item: item,
                isLoading: _openingSessionId == item.sessionId,
                onTap: () => unawaited(_openSessionItem(item)),
              ),
          ]),
        ],
        if (overview.hasWaitingToCollectSection) ...[
          SizedBox(key: _collectSectionKey, height: AppSpacing.lg),
          ActivitySectionHeader(
            icon: Icons.south_west_rounded,
            iconBg: colors.tealSoftBg,
            iconFg: colors.tealFg,
            title: AppStrings.activitySectionWaitingToCollect,
            trailingText:
                '${overview.waitingToCollectSessions.length + overview.incomingUnpaidTransfers.length}',
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          ..._spacedItems([
            for (final item in overview.waitingToCollectSessions)
              ActivitySessionCard(
                key: ValueKey('activity_collect_${item.sessionId}'),
                item: item,
                isLoading: _openingSessionId == item.sessionId,
                onTap: () => unawaited(_openSessionItem(item)),
              ),
            for (final tr in overview.incomingUnpaidTransfers)
              ActivityTransferCard(
                key: ValueKey('activity_incoming_transfer_${tr.transferId}'),
                transfer: tr,
                onTap: () => unawaited(_openTransfer(tr)),
              ),
          ]),
        ],
        if (overview.hasInProgressOrUpcoming) ...[
          const SizedBox(height: AppSpacing.lg),
          ActivitySectionHeader(
            icon: Icons.bolt_rounded,
            iconBg: colors.primarySoftBg,
            iconFg: colors.primaryFg,
            title: AppStrings.activitySectionInProgressUpcoming,
            trailingText:
                '${overview.liveSessions.length + overview.draftSessions.length + overview.upcomingSubscriptions.length}',
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          ..._spacedItems([
            for (final item in overview.liveSessions)
              ActivitySessionCard(
                key: ValueKey('activity_live_${item.sessionId}'),
                item: item,
                isLoading: _openingSessionId == item.sessionId,
                onTap: () => unawaited(_openSessionItem(item)),
              ),
            for (final item in overview.draftSessions)
              ActivitySessionCard(
                key: ValueKey('activity_draft_${item.sessionId}'),
                item: item,
                isLoading: _openingSessionId == item.sessionId,
                onTap: () => unawaited(_openSessionItem(item)),
              ),
            for (final sub in overview.upcomingSubscriptions)
              ActivityUpcomingSubscriptionCard(
                key: ValueKey('activity_upcoming_sub_${sub.templateId}'),
                item: sub,
                onTap: () => unawaited(_openUpcomingSubscription(sub)),
              ),
          ]),
        ],
      ],
    );
  }

  Widget _buildHistoryView() {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final history = ref.watch(activityHistoryProvider);
    final notifier = ref.read(activityHistoryProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ActivityFilterBar(
          selectedStatus: history.statusFilter,
          selectedCategory: history.categoryFilter,
          onStatusChanged: (status) => unawaited(notifier.setStatus(status)),
          onCategoryChanged: (cat) => unawaited(notifier.setCategory(cat)),
          onClear: () => unawaited(notifier.clearFilters()),
        ),
        const SizedBox(height: AppSpacing.md),
        if (history.isLoading && history.items.isEmpty)
          const ActivityLoadingSkeleton(includeBalanceStrip: false)
        else if (history.errorMessage != null && history.items.isEmpty)
          ActivityEmptyCard(
            icon: Icons.cloud_off_rounded,
            iconBg: colors.surface,
            iconFg: colors.errorFg,
            title: AppStrings.activityLoadError,
            subtitle: history.errorMessage!,
            actionLabel: 'Retry',
            actionIcon: Icons.refresh_rounded,
            isError: true,
            onAction: () => unawaited(notifier.refresh()),
          )
        else if (history.items.isEmpty)
          ActivityEmptyCard(
            icon: history.hasActiveFilters
                ? Icons.filter_list_off_rounded
                : Icons.history_rounded,
            iconBg: colors.infoSoftBg,
            iconFg: colors.infoFg,
            title: history.hasActiveFilters
                ? AppStrings.activityNoMatchesTitle
                : AppStrings.activityEmptyTitle,
            subtitle: history.hasActiveFilters
                ? AppStrings.activityNoMatchesSubtitle
                : AppStrings.activityEmptySubtitle,
            actionLabel: history.hasActiveFilters
                ? AppStrings.activityClearFiltersCTA
                : AppStrings.activityStartSplitCTA,
            actionIcon: history.hasActiveFilters
                ? Icons.clear_all_rounded
                : Icons.add_rounded,
            onAction: history.hasActiveFilters
                ? () => unawaited(notifier.clearFilters())
                : _goToHome,
          )
        else ...[
          if (history.isLoading) ...[
            LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: colors.infoSoftBg,
              color: colors.infoFg,
            ),
            const SizedBox(height: AppSpacing.sm),
          ],
          ..._buildDateGroupedHistory(history.items, theme, colors),
          if (history.errorMessage != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              history.errorMessage!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.errorFg,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (history.hasMore) ...[
            const SizedBox(height: AppSpacing.md),
            Center(
              child: OutlinedButton.icon(
                key: const ValueKey('activity_load_more_btn'),
                onPressed: history.isLoadingMore
                    ? null
                    : () => unawaited(notifier.loadMore()),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(180, 48),
                  foregroundColor: colors.infoFg,
                  side: BorderSide(color: colors.infoBorder, width: 1.5),
                ),
                icon: history.isLoadingMore
                    ? SpliqoProgressIndicator.compact(
                        size: 16,
                        color: colors.infoFg,
                      )
                    : const Icon(Icons.expand_more_rounded, size: 18),
                label: const Text(AppStrings.activityLoadMoreCTA),
              ),
            ),
          ],
        ],
      ],
    );
  }

  List<Widget> _buildDateGroupedHistory(
    List<ActivitySessionItem> items,
    ThemeData theme,
    AppSemanticColors colors,
  ) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final widgets = <Widget>[];
    String? lastGroup;

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      final ts = (item.updatedAt ?? item.finalizedAt ?? item.createdAt)
          ?.toLocal();
      final group = _historyDateGroup(ts, today);
      if (group != lastGroup) {
        if (lastGroup != null) {
          widgets.add(const SizedBox(height: AppSpacing.md + 2));
        }
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.sm),
            child: Text(
              group,
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.textSecondary,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        );
        lastGroup = group;
      } else {
        widgets.add(const SizedBox(height: AppSpacing.sm));
      }
      widgets.add(
        ActivitySessionCard(
          key: ValueKey('activity_history_${item.sessionId}'),
          item: item,
          isLoading: _openingSessionId == item.sessionId,
          onTap: () => unawaited(_openSessionItem(item)),
        ),
      );
    }
    return widgets;
  }

  String _historyDateGroup(DateTime? ts, DateTime today) {
    if (ts == null) {
      return 'Earlier';
    }
    final day = DateTime(ts.year, ts.month, ts.day);
    final diff = today.difference(day).inDays;
    if (diff <= 0) {
      return 'Today';
    }
    if (diff < 7) {
      return 'This Week';
    }
    if (day.year == today.year && day.month == today.month) {
      return 'This Month';
    }
    return 'Earlier';
  }

  List<Widget> _spacedItems(List<Widget> children) {
    final result = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        result.add(const SizedBox(height: AppSpacing.sm));
      }
      result.add(children[i]);
    }
    return result;
  }
}
