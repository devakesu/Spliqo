import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/theme/app_typography.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/casual_purchase_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_screen.dart';
import 'package:spliqo/presentation/screens/events_hub_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/subscriptions_hub_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/event_ticket_entry_dialog.dart';
import 'package:spliqo/presentation/widgets/food_bill_entry_dialog.dart';
import 'package:spliqo/presentation/widgets/join_room_sheet.dart';
import 'package:spliqo/presentation/widgets/others_category_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/split_category_grid.dart';
import 'package:spliqo/presentation/widgets/travel/travel_invite_accept_sheet.dart';
import 'package:spliqo/presentation/widgets/travel_category_dialog.dart';
import 'package:spliqo/presentation/widgets/travel_ticket_entry_dialog.dart';
import 'package:spliqo/state/session_providers.dart';

/// Home screen featuring the Spliqo brand intro, primary split actions,
/// host-only draft splits, and active sessions.
class HomeScreen extends ConsumerStatefulWidget {
  const new({this.initialJoinCode, super.key});

  /// Optional join code passed from a `devakesu-spliqo://join/<code>` deep link.
  /// Non-null empty string opens the Join Split sheet with no prefilled code.
  final String? initialJoinCode;

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen>
    with RouteAware, WidgetsBindingObserver {
  String? _resumingDraftId;
  String? _lastHandledJoinParam;
  ModalRoute<void>? _subscribedRoute;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _maybeOpenJoinSheetFromDeepLink(widget.initialJoinCode);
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
    if (_subscribedRoute != null) {
      appRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didPopNext() {
    _refreshHomeLists();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshHomeLists();
    }
  }

  void _refreshHomeLists() {
    if (!mounted) {
      return;
    }
    ref
      ..invalidate(hostDraftSessionsProvider)
      ..invalidate(activeSessionsProvider);
  }

  @override
  void didUpdateWidget(covariant HomeScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialJoinCode != oldWidget.initialJoinCode) {
      _maybeOpenJoinSheetFromDeepLink(widget.initialJoinCode);
    }
  }

  void _maybeOpenJoinSheetFromDeepLink(String? rawJoin) {
    if (rawJoin == null) {
      _lastHandledJoinParam = null;
      return;
    }
    if (_lastHandledJoinParam == rawJoin) {
      return;
    }
    _lastHandledJoinParam = rawJoin;
    final token = rawJoin.trim().isEmpty ? null : rawJoin.trim();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      if (GoRouter.maybeOf(context) != null) {
        context.go(AppRoutes.home);
      }
      unawaited(_openJoinSheet(initialToken: token));
    });
  }

  Future<void> _openJoinSheet({String? initialToken}) async {
    final result = await JoinRoomSheet.show(
      context,
      initialToken: initialToken,
    );
    if (result != null && mounted) {
      if (result.category.isSubscription) {
        final router = GoRouter.maybeOf(context);
        if (router != null) {
          await router.push(AppRoutes.subscriptionDetailPath(result.sessionId));
        }
      } else {
        await pushSessionDestination(
          context,
          sessionDestinationRoute(
            sessionId: result.sessionId,
            category: result.category,
            status: SessionStatus.active,
            isHost: false,
          ),
        );
      }
      _refreshHomeLists();
    }
  }

  Future<void> _pushTravelRide(TravelRideRouteArgs args) async {
    if (GoRouter.maybeOf(context) != null) {
      await context.push(AppRoutes.travelRide, extra: args);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => TravelRideScreen(args: args)),
      );
    }
    _refreshHomeLists();
  }

  Future<void> _handleResumeTravelRideActive(String sessionId) async {
    if (_resumingDraftId != null) {
      return;
    }
    setState(() => _resumingDraftId = sessionId);
    try {
      final fullSession = await ref
          .read(sessionRepositoryProvider)
          .fetchSession(sessionId);
      if (!mounted) {
        return;
      }
      setState(() => _resumingDraftId = null);
      await pushSessionDestination(
        context,
        sessionDestinationRoute(
          sessionId: fullSession.id,
          category: fullSession.category,
          status: fullSession.status,
          isHost: true,
          initialSession: fullSession,
        ),
      );
      _refreshHomeLists();
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _resumingDraftId = null);
      SpliqoToast.error(context, 'Could not open this ride split.');
    }
  }

  Future<void> _handleResumeTravelActive(String sessionId) async {
    if (_resumingDraftId != null) {
      return;
    }
    setState(() => _resumingDraftId = sessionId);
    try {
      final fullSession = await ref
          .read(sessionRepositoryProvider)
          .fetchSession(sessionId);
      if (!mounted) {
        return;
      }
      setState(() => _resumingDraftId = null);
      await pushSessionDestination(
        context,
        sessionDestinationRoute(
          sessionId: fullSession.id,
          category: fullSession.category,
          status: fullSession.status,
          isHost: true,
          initialSession: fullSession,
        ),
      );
      _refreshHomeLists();
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _resumingDraftId = null);
      SpliqoToast.error(context, 'Could not open this trip split.');
    }
  }

  Future<void> _handleActiveSplitTap(ActiveSessionSummary item) async {
    final session = item.session;

    if (!item.isHost && !item.myAccepted) {
      final accepted = await TravelInviteAcceptSheet.show(
        context,
        summary: item,
        onAccept: () async {
          await ref
              .read(sessionRepositoryProvider)
              .acceptSessionInvitation(session.id);
          ref.invalidate(activeSessionsProvider);
        },
      );
      if (!accepted || !mounted) {
        return;
      }
      await pushSessionDestination(
        context,
        sessionDestinationRoute(
          sessionId: session.id,
          category: session.category,
          status: session.status,
          isHost: false,
        ),
      );
      _refreshHomeLists();
      return;
    }

    if (item.isHost &&
        !item.isFinalized &&
        session.status != SessionStatus.reviewing &&
        session.category.isTravel) {
      if (session.category.isRide) {
        await _handleResumeTravelRideActive(session.id);
      } else {
        await _handleResumeTravelActive(session.id);
      }
      return;
    }

    await pushSessionDestination(
      context,
      sessionDestinationRoute(
        sessionId: session.id,
        category: session.category,
        status: session.status,
        isHost: item.isHost,
      ),
    );
    _refreshHomeLists();
  }

  Future<void> _pushFoodBill(FoodBillRouteArgs args) async {
    if (GoRouter.maybeOf(context) != null) {
      await context.push(AppRoutes.foodBill, extra: args);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => FoodBillFormScreen(args: args)),
      );
    }
    if (mounted) {
      ref
        ..invalidate(hostDraftSessionsProvider)
        ..invalidate(activeSessionsProvider);
    }
  }

  Future<void> _pushTravelTransit(TravelTransitRouteArgs args) async {
    if (GoRouter.maybeOf(context) != null) {
      await context.push(AppRoutes.travelTransit, extra: args);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TravelTransitScreen(args: args),
        ),
      );
    }
    _refreshHomeLists();
  }

  Future<void> _handleTravelTap() async {
    final sub = await TravelCategoryDialog.show(context);
    if (sub == null || !mounted) {
      return;
    }
    if (sub == TravelSubCategory.autoTaxi) {
      await _pushTravelRide(const TravelRideRouteArgs());
      return;
    }
    final transitType = sub == TravelSubCategory.train
        ? TravelTransitType.train
        : TravelTransitType.busMetro;
    final selectedMode = await TravelTicketEntryDialog.show(context);
    if (selectedMode == null || !mounted) {
      return;
    }
    await _pushTravelTransit(
      TravelTransitRouteArgs(mode: selectedMode, transitType: transitType),
    );
  }

  Future<void> _handleSubscriptionsTap() async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(AppRoutes.subscriptions);
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const SubscriptionsHubScreen()),
      );
    }
    _refreshHomeLists();
  }

  Future<void> _handleOthersTap() async {
    final choice = await OthersCategoryDialog.show(context);
    if (choice == null || !mounted) {
      return;
    }
    final router = GoRouter.maybeOf(context);
    switch (choice) {
      case OthersSubCategory.events:
        if (router != null) {
          await router.push(AppRoutes.events);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(builder: (_) => const EventsHubScreen()),
          );
        }
      case OthersSubCategory.tickets:
        final mode = await EventTicketEntryDialog.show(context);
        if (mode == null || !mounted) {
          return;
        }
        final args = EventTicketRouteArgs(mode: mode);
        if (router != null) {
          await router.push(AppRoutes.otherTickets, extra: args);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => EventTicketScreen(args: args),
            ),
          );
        }
      case OthersSubCategory.purchases:
        const args = CasualPurchaseRouteArgs();
        if (router != null) {
          await router.push(AppRoutes.otherPurchase, extra: args);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const CasualPurchaseScreen(args: args),
            ),
          );
        }
    }
    _refreshHomeLists();
  }

  Future<void> _handleFoodTap() async {
    final selectedMode = await FoodBillEntryDialog.show(context);
    if (selectedMode == null || !mounted) {
      return;
    }
    await _pushFoodBill(FoodBillRouteArgs(mode: selectedMode));
  }

  Future<void> _handleResumeDraft(SessionModel draft) async {
    if (_resumingDraftId != null) {
      return;
    }
    setState(() => _resumingDraftId = draft.id);
    try {
      final fullSession = await ref
          .read(sessionRepositoryProvider)
          .fetchSession(draft.id);
      if (!mounted) {
        return;
      }
      setState(() => _resumingDraftId = null);
      await pushSessionDestination(
        context,
        sessionDestinationRoute(
          sessionId: fullSession.id,
          category: fullSession.category,
          status: fullSession.status,
          isHost: true,
          initialSession: fullSession,
        ),
      );
      _refreshHomeLists();
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _resumingDraftId = null);
      SpliqoToast.error(context, AppStrings.draftSplitsResumeError);
    }
  }

  Future<void> _showAllDraftsSheet(
    BuildContext context,
    List<SessionModel> drafts,
  ) async {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    final loadedSession = await showModalBottomSheet<SessionModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetContext) {
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.72;
        String? loadingDraftId;
        String? sheetError;

        return StatefulBuilder(
          builder: (stateContext, setSheetState) {
            Future<void> onDraftTap(SessionModel draft) async {
              if (loadingDraftId != null) {
                return;
              }
              setSheetState(() {
                loadingDraftId = draft.id;
                sheetError = null;
              });
              try {
                final fullSession = await ref
                    .read(sessionRepositoryProvider)
                    .fetchSession(draft.id);
                if (!sheetContext.mounted) {
                  return;
                }
                Navigator.of(sheetContext).pop(fullSession);
              } on Object {
                if (!stateContext.mounted) {
                  return;
                }
                setSheetState(() {
                  loadingDraftId = null;
                  sheetError = AppStrings.draftSplitsResumeError;
                });
              }
            }

            return SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxHeight),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const SizedBox(height: AppSpacing.sm),
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: colors.borderStrong,
                          borderRadius: AppRadius.roundedFull,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md + 4,
                        AppSpacing.md,
                        AppSpacing.md + 4,
                        AppSpacing.sm,
                      ),
                      child: Row(
                        children: [
                          _SectionIconBadge(
                            icon: Icons.edit_note_rounded,
                            bgColor: colors.warningSoftBg,
                            fgColor: colors.warningFg,
                          ),
                          const SizedBox(width: AppSpacing.sm + 2),
                          Expanded(
                            child: Text(
                              AppStrings.draftSplitsAllTitle,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                          Text(
                            '${drafts.length} saved',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: colors.border),
                    if (sheetError != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpacing.md + 4,
                          AppSpacing.sm,
                          AppSpacing.md + 4,
                          0,
                        ),
                        child: Text(
                          sheetError!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.errorFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(AppSpacing.md + 4),
                        itemCount: drafts.length,
                        separatorBuilder: (_, _) =>
                            const SizedBox(height: AppSpacing.sm),
                        itemBuilder: (_, index) {
                          final draft = drafts[index];
                          final isThisLoading = loadingDraftId == draft.id;
                          return _DraftSplitCard(
                            key: ValueKey('sheet_draft_split_card_${draft.id}'),
                            draft: draft,
                            isLoading: isThisLoading,
                            colors: colors,
                            onTap: loadingDraftId != null
                                ? () {}
                                : () => unawaited(onDraftTap(draft)),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    if (loadedSession != null && mounted) {
      await pushSessionDestination(
        context,
        sessionDestinationRoute(
          sessionId: loadedSession.id,
          category: loadedSession.category,
          status: loadedSession.status,
          isHost: true,
          initialSession: loadedSession,
        ),
      );
      _refreshHomeLists();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final draftsAsync = ref.watch(hostDraftSessionsProvider);
    final drafts = draftsAsync.asData?.value ?? const <SessionModel>[];
    final visibleDrafts = drafts.take(2).toList();
    final remainingDraftsCount = drafts.length - visibleDrafts.length;

    final activeAsync = ref.watch(activeSessionsProvider);
    final rawActiveSplits =
        activeAsync.asData?.value ?? const <ActiveSessionSummary>[];
    // Event-linked finalized sessions settle inside their Event Ledger, not standalone Home cards.
    final activeSplits = rawActiveSplits
        .where((s) => !(s.session.eventId != null && s.isFinalized))
        .toList();

    final latestDraftTime = _latestSessionTime(drafts);
    final latestActiveTime = _latestSessionTime(
      activeSplits.map((s) => s.session),
    );
    final showActiveFirst =
        drafts.isNotEmpty &&
        activeSplits.isNotEmpty &&
        latestActiveTime != null &&
        (latestDraftTime == null || latestActiveTime.isAfter(latestDraftTime));

    final draftSection = _buildDraftSplitsSection(
      context: context,
      theme: theme,
      colors: colors,
      drafts: drafts,
      visibleDrafts: visibleDrafts,
      remainingDraftsCount: remainingDraftsCount,
    );
    final activeSection = _buildActiveSplitsSection(
      theme: theme,
      colors: colors,
      activeAsync: activeAsync,
      activeSplits: activeSplits,
    );

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: colors.primaryFg,
          backgroundColor: colors.surface,
          onRefresh: () async {
            ref
              ..invalidate(hostDraftSessionsProvider)
              ..invalidate(activeSessionsProvider);
            await Future.wait<Object?>([
              ref.read(hostDraftSessionsProvider.future),
              ref.read(activeSessionsProvider.future),
            ]);
          },
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md + 4,
              AppSpacing.lg,
              AppSpacing.md + 4,
              108,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Brand Logo + Stylish Intro
                _buildBrandIntro(theme, colors, isDark),
                const SizedBox(height: AppSpacing.lg + 4),

                // Section Title: Start a New Split
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        gradient: AppGradients.primaryAction,
                        borderRadius: AppRadius.roundedSm,
                      ),
                      child: const Icon(
                        Icons.add_rounded,
                        color: AppColors.white,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 4),
                    Expanded(
                      child: Text(
                        AppStrings.startNewSplitCTA,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm + 4),

                // 2x2 Split Category Grid
                SplitCategoryGrid(
                  onFoodTap: () => unawaited(_handleFoodTap()),
                  onTravelTap: () => unawaited(_handleTravelTap()),
                  onSubscriptionsTap: () =>
                      unawaited(_handleSubscriptionsTap()),
                  onOthersTap: () => unawaited(_handleOthersTap()),
                ),
                const SizedBox(height: AppSpacing.md),

                // Secondary Action: Join an active Split Session (condensed 1-line)
                _buildJoinCodeCard(
                  theme: theme,
                  colors: colors,
                  onTap: () => unawaited(_openJoinSheet()),
                ),

                if (showActiveFirst) ...[
                  ...activeSection,
                  ...draftSection,
                ] else ...[
                  ...draftSection,
                  ...activeSection,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  DateTime? _latestSessionTime(Iterable<SessionModel> sessions) {
    DateTime? latest;
    for (final session in sessions) {
      final candidate = session.updatedAt ?? session.createdAt;
      if (candidate == null) {
        continue;
      }
      if (latest == null || candidate.isAfter(latest)) {
        latest = candidate;
      }
    }
    return latest;
  }

  List<Widget> _buildDraftSplitsSection({
    required BuildContext context,
    required ThemeData theme,
    required AppSemanticColors colors,
    required List<SessionModel> drafts,
    required List<SessionModel> visibleDrafts,
    required int remainingDraftsCount,
  }) {
    if (drafts.isEmpty) {
      return const [];
    }
    return [
      const SizedBox(height: AppSpacing.xl),
      _buildSectionHeader(
        theme: theme,
        colors: colors,
        icon: Icons.edit_note_rounded,
        iconBgColor: colors.warningSoftBg,
        iconFgColor: colors.warningFg,
        title: AppStrings.draftSplitsTitle,
        trailingText: '${drafts.length} saved',
      ),
      const SizedBox(height: AppSpacing.sm + 2),
      for (var i = 0; i < visibleDrafts.length; i++) ...[
        if (i > 0) const SizedBox(height: AppSpacing.sm),
        _DraftSplitCard(
          key: ValueKey('draft_split_card_${visibleDrafts[i].id}'),
          draft: visibleDrafts[i],
          isLoading: _resumingDraftId == visibleDrafts[i].id,
          colors: colors,
          onTap: () => unawaited(_handleResumeDraft(visibleDrafts[i])),
        ),
      ],
      if (remainingDraftsCount > 0) ...[
        const SizedBox(height: AppSpacing.sm),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            key: const ValueKey('draft_splits_view_more_btn'),
            onPressed: () => unawaited(_showAllDraftsSheet(context, drafts)),
            style: TextButton.styleFrom(
              foregroundColor: colors.primaryFg,
              minimumSize: const Size(48, 48),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 4,
              ),
            ),
            icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 18),
            label: Text(
              '${AppStrings.draftSplitsViewMore} ($remainingDraftsCount)',
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildActiveSplitsSection({
    required ThemeData theme,
    required AppSemanticColors colors,
    required AsyncValue<List<ActiveSessionSummary>> activeAsync,
    required List<ActiveSessionSummary> activeSplits,
  }) {
    return [
      const SizedBox(height: AppSpacing.xl),
      _buildSectionHeader(
        theme: theme,
        colors: colors,
        icon: Icons.bolt_rounded,
        iconBgColor: colors.primarySoftBg,
        iconFgColor: colors.primaryFg,
        title: AppStrings.activeSessionsTitle,
        trailingText: '${activeSplits.length} live',
      ),
      const SizedBox(height: AppSpacing.sm + 2),
      if (activeSplits.isEmpty && activeAsync.hasError)
        _buildActiveErrorCard(theme, colors)
      else if (activeSplits.isEmpty)
        _buildEmptyStateCard(theme, colors)
      else
        for (var i = 0; i < activeSplits.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.sm),
          _ActiveSplitCard(
            key: ValueKey('active_split_card_${activeSplits[i].session.id}'),
            summary: activeSplits[i],
            colors: colors,
            onTap: () => unawaited(_handleActiveSplitTap(activeSplits[i])),
          ),
        ],
    ];
  }

  Widget _buildSectionHeader({
    required ThemeData theme,
    required AppSemanticColors colors,
    required IconData icon,
    required Color iconBgColor,
    required Color iconFgColor,
    required String title,
    required String trailingText,
  }) {
    return Row(
      children: [
        _SectionIconBadge(
          icon: icon,
          bgColor: iconBgColor,
          fgColor: iconFgColor,
        ),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              color: colors.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          trailingText,
          style: theme.textTheme.labelMedium?.copyWith(
            color: colors.textMuted,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _buildBrandIntro(
    ThemeData theme,
    AppSemanticColors colors,
    bool isDark,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Hero(
              tag: 'spliqo-brand-logo',
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  borderRadius: AppRadius.roundedLg,
                  border: Border.all(color: colors.border, width: 1.5),
                  boxShadow: isDark ? null : AppShadows.floatingSurface,
                ),
                child: ClipRRect(
                  borderRadius: AppRadius.roundedLg,
                  child: Image.asset(
                    'assets/images/spliqo_logo.png',
                    width: 72,
                    height: 72,
                    fit: BoxFit.cover,
                    semanticLabel: AppStrings.appName,
                  ),
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.appName,
                    style: AppTypography.displayLarge.copyWith(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.9,
                      height: 1.05,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    AppStrings.appTagline,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      color: colors.primaryFg,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildJoinCodeCard({
    required ThemeData theme,
    required AppSemanticColors colors,
    required VoidCallback onTap,
  }) {
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedLg,
        side: BorderSide(color: colors.border, width: 1.2),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedLg,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 6,
              vertical: AppSpacing.sm + 2,
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    gradient: AppGradients.secondaryOcean,
                    borderRadius: AppRadius.roundedSm,
                  ),
                  child: const Icon(
                    Icons.group_add_rounded,
                    color: AppColors.white,
                    size: 18,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Text(
                    AppStrings.joinWithCodeCTA,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: colors.textPrimary,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.1,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.textMuted,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildActiveErrorCard(ThemeData theme, AppSemanticColors colors) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md + 4),
      decoration: BoxDecoration(
        color: colors.errorSoftBg,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.errorBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, color: colors.errorFg, size: 22),
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Text(
              'Could not load active splits. Pull down or tap Retry.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textPrimary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.xs),
          TextButton(
            onPressed: _refreshHomeLists,
            style: TextButton.styleFrom(
              foregroundColor: colors.errorFg,
              minimumSize: const Size(48, 48),
            ),
            child: const Text(
              'Retry',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyStateCard(ThemeData theme, AppSemanticColors colors) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xl,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: colors.primarySoftBg,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.receipt_long_outlined,
              size: 28,
              color: colors.primaryFg,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            AppStrings.noActiveSessions,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            AppStrings.noActiveSessionsSubtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionIconBadge extends StatelessWidget {
  const new({required this.icon, required this.bgColor, required this.fgColor});

  final IconData icon;
  final Color bgColor;
  final Color fgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: AppRadius.roundedSm,
      ),
      child: Icon(icon, size: 18, color: fgColor),
    );
  }
}

class _ActiveSplitCard extends StatelessWidget {
  const new({
    required this.summary,
    required this.colors,
    required this.onTap,
    super.key,
  });

  final ActiveSessionSummary summary;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = summary.session;
    final terms = SessionTerminology(session.category);
    final isTravel = terms.isTravel;
    final isSubscription = session.category.isSubscription;
    final leadingIcon = _resolveHomeSessionIcon(session);
    final isUnacceptedInvite = !summary.isHost && !summary.myAccepted;
    final isReviewing = session.status == SessionStatus.reviewing;
    final isFinalized = summary.isFinalized;
    final needsAttention =
        isUnacceptedInvite ||
        (isFinalized
            ? (summary.isHost
                  ? summary.pendingConfirmationCount > 0
                  : summary.myPayStatus == PayStatus.pending)
            : isReviewing);

    final Color statusBg;
    final Color statusFg;
    final Color iconBg;
    final Color borderColor;
    final String statusLabel;
    final String progressCopy;

    if (isUnacceptedInvite) {
      statusBg = colors.warningBadgeBg;
      statusFg = colors.warningFg;
      iconBg = colors.warningSoftBg;
      borderColor = colors.warningBorder;
      statusLabel = AppStrings.activeSplitNotAcceptedPill;
      progressCopy = summary.myAssignedItemNames.isNotEmpty
          ? summary.myAssignedItemNames.join(', ')
          : 'Tap to review & accept';
    } else if (isFinalized) {
      if (summary.isHost) {
        if (summary.pendingConfirmationCount > 0) {
          statusBg = colors.warningBadgeBg;
          statusFg = colors.warningFg;
          iconBg = colors.warningSoftBg;
          borderColor = colors.warningBorder;
          statusLabel = AppStrings.activeSplitConfirmPill;
          progressCopy =
              '${summary.pendingConfirmationCount} awaiting confirmation';
        } else {
          statusBg = colors.infoSoftBg;
          statusFg = colors.infoFg;
          iconBg = colors.infoSoftBg;
          borderColor = colors.infoBorder;
          statusLabel = AppStrings.activeSplitSettlingPill;
          progressCopy = '${summary.unsettledCount} remaining to settle';
        }
      } else if (summary.myPayStatus == PayStatus.pending) {
        statusBg = colors.warningBadgeBg;
        statusFg = colors.warningFg;
        iconBg = colors.warningSoftBg;
        borderColor = colors.warningBorder;
        statusLabel = AppStrings.activeSplitPendingPill;
        progressCopy = 'Waiting for host to confirm';
      } else {
        statusBg = isSubscription ? colors.primarySoftBg : colors.infoSoftBg;
        statusFg = isSubscription ? colors.primaryFg : colors.infoFg;
        iconBg = isSubscription ? colors.primarySoftBg : colors.infoSoftBg;
        borderColor = isSubscription ? colors.primaryBorder : colors.infoBorder;
        statusLabel = AppStrings.activeSplitSettlingPill;
        progressCopy = 'Payment pending';
      }
    } else if (isReviewing) {
      statusBg = colors.warningBadgeBg;
      statusFg = colors.warningFg;
      iconBg = colors.warningSoftBg;
      borderColor = colors.warningBorder;
      statusLabel = AppStrings.activeSplitReviewingPill;
      progressCopy =
          '${summary.participantCount} joined · '
          '${summary.completedCount}/${summary.participantCount} done';
    } else {
      statusBg = isTravel ? colors.infoSoftBg : colors.successBadgeBg;
      statusFg = isTravel ? colors.infoFg : colors.successFg;
      iconBg = isTravel ? colors.infoSoftBg : colors.primarySoftBg;
      borderColor = needsAttention
          ? colors.warningBorder
          : (isTravel ? colors.infoBorder : colors.primaryBorder);
      statusLabel = AppStrings.activeSplitLivePill;
      progressCopy =
          '${summary.participantCount} joined · '
          '${summary.completedCount}/${summary.participantCount} done';
    }

    final roleLabel = summary.isHost
        ? AppStrings.activeSplitHostBadge
        : AppStrings.activeSplitJoinedBadge;

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedLg,
        side: BorderSide(color: borderColor),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedLg,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 6,
              vertical: AppSpacing.sm + 4,
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: iconBg,
                    borderRadius: AppRadius.roundedSm,
                  ),
                  child: Icon(leadingIcon, size: 20, color: statusFg),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        session.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxs + 2),
                      Wrap(
                        spacing: AppSpacing.xs + 2,
                        runSpacing: AppSpacing.xxs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xs + 2,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: statusBg,
                              borderRadius: AppRadius.roundedFull,
                            ),
                            child: Text(
                              statusLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: statusFg,
                                fontWeight: FontWeight.w800,
                                fontSize: 10,
                              ),
                            ),
                          ),
                          if (!isSubscription || summary.isHost)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs + 2,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceVariant,
                                borderRadius: AppRadius.roundedFull,
                              ),
                              child: Text(
                                roleLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.textSecondary,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                          Text(
                            progressCopy,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.textMuted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  CurrencyFormatter.formatPaise(session.totalPaise),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: colors.textMuted,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Resolves the distinct category/sub-category icon for Home split cards.
IconData _resolveHomeSessionIcon(SessionModel session) {
  switch (session.category) {
    case SessionCategory.food:
      return Icons.restaurant_rounded;
    case SessionCategory.travelTransit:
      return switch (session.billMetadata['transit_type']) {
        'train' => Icons.train_rounded,
        'bus_metro' => Icons.directions_bus_rounded,
        _ => Icons.directions_transit_rounded,
      };
    case SessionCategory.travelRide:
      return switch (session.billMetadata['vehicle_type']) {
        'self_drive' => Icons.directions_car_rounded,
        _ => Icons.local_taxi_rounded,
      };
    case SessionCategory.otherPurchase:
      return casualPurchaseIcon(session.billMetadata['icon_key']);
    case SessionCategory.otherTicket:
      return eventKindIcon(session.billMetadata['event_kind']);
    case SessionCategory.subscription:
      final explicitKey = session.billMetadata['icon_key']?.trim();
      if (explicitKey != null && explicitKey.isNotEmpty) {
        return subscriptionIconForKey(explicitKey);
      }
      final lower = session.title.toLowerCase();
      if (lower.contains('gas')) {
        return subscriptionIconForKey('gas');
      }
      if (lower.contains('electric') ||
          lower.contains('kseb') ||
          lower.contains('bescom') ||
          lower.contains('power')) {
        return subscriptionIconForKey('electricity');
      }
      if (lower.contains('water')) {
        return subscriptionIconForKey('water');
      }
      if (lower.contains('wifi') ||
          lower.contains('broadband') ||
          lower.contains('internet')) {
        return subscriptionIconForKey('wifi');
      }
      if (lower.contains('netflix') ||
          lower.contains('prime') ||
          lower.contains('hotstar') ||
          lower.contains('youtube') ||
          lower.contains('stream')) {
        return subscriptionIconForKey('streaming');
      }
      if (lower.contains('spotify') ||
          lower.contains('music') ||
          lower.contains('apple')) {
        return subscriptionIconForKey('music');
      }
      if (lower.contains('rent') ||
          lower.contains('flat') ||
          lower.contains('house')) {
        return subscriptionIconForKey('rent');
      }
      if (lower.contains('cloud') ||
          lower.contains('icloud') ||
          lower.contains('drive')) {
        return subscriptionIconForKey('cloud');
      }
      if (lower.contains('gym') || lower.contains('fit')) {
        return subscriptionIconForKey('gym');
      }
      return subscriptionIconForKey('subscription');
  }
}

class _DraftSplitCard extends StatelessWidget {
  const new({
    required this.draft,
    required this.isLoading,
    required this.colors,
    required this.onTap,
    super.key,
  });

  final SessionModel draft;
  final bool isLoading;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final terms = SessionTerminology(draft.category);
    final isTravel = terms.isTravel;
    final isSubscription = draft.category.isSubscription;
    final needsBill =
        isSubscription && draft.templateId != null && draft.totalPaise == 0;
    final updatedLabel = _formatRelativeUpdated(
      draft.updatedAt ?? draft.createdAt,
    );

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedLg,
        side: BorderSide(color: colors.border),
      ),
      child: InkWell(
        onTap: isLoading ? null : onTap,
        borderRadius: AppRadius.roundedLg,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 6,
              vertical: AppSpacing.sm + 4,
            ),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: isSubscription
                        ? colors.primarySoftBg
                        : (isTravel
                              ? colors.infoSoftBg
                              : colors.secondarySoftBg),
                    borderRadius: AppRadius.roundedSm,
                  ),
                  child: Icon(
                    _resolveHomeSessionIcon(draft),
                    size: 20,
                    color: isSubscription
                        ? colors.primaryFg
                        : (isTravel ? colors.infoFg : colors.secondaryFg),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        draft.title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xxs + 1),
                      Wrap(
                        spacing: AppSpacing.xs + 2,
                        runSpacing: AppSpacing.xxs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xs + 2,
                              vertical: 1,
                            ),
                            decoration: BoxDecoration(
                              color: colors.warningBadgeBg,
                              borderRadius: AppRadius.roundedFull,
                            ),
                            child: Text(
                              AppStrings.foodBillDraftBadge,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.warningFg,
                                fontWeight: FontWeight.w800,
                                fontSize: 10,
                                letterSpacing: 0.4,
                              ),
                            ),
                          ),
                          if (needsBill)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs + 2,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colors.infoSoftBg,
                                borderRadius: AppRadius.roundedFull,
                                border: Border.all(color: colors.infoBorder),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.document_scanner_rounded,
                                    size: 10,
                                    color: colors.infoFg,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    'BILL NEEDED',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.infoFg,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 10,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (updatedLabel != null)
                            Text(
                              updatedLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(
                  CurrencyFormatter.formatPaise(draft.totalPaise),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                SizedBox(width: isLoading ? AppSpacing.sm + 4 : AppSpacing.xs),
                if (isLoading)
                  SpliqoProgressIndicator.compact(
                    size: 18,
                    color: colors.primaryFg,
                  )
                else
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colors.textMuted,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String? _formatRelativeUpdated(DateTime? timestamp) {
  if (timestamp == null) {
    return null;
  }
  final diff = DateTime.now().difference(timestamp.toLocal());
  if (diff.isNegative || diff.inMinutes < 1) {
    return 'Just now';
  }
  if (diff.inMinutes < 60) {
    return '${diff.inMinutes}m ago';
  }
  if (diff.inHours < 24) {
    return '${diff.inHours}h ago';
  }
  if (diff.inDays == 1) {
    return 'Yesterday';
  }
  if (diff.inDays < 7) {
    return '${diff.inDays}d ago';
  }
  final local = timestamp.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${local.day} ${months[local.month - 1]}';
}
