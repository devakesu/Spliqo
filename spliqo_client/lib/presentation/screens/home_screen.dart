import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/constants/feature_flags.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/theme/app_typography.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/casual_purchase_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_screen.dart';
import 'package:spliqo/presentation/screens/events_hub_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/home_splits_list_screen.dart';
import 'package:spliqo/presentation/screens/subscriptions_hub_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/event_ticket_entry_dialog.dart';
import 'package:spliqo/presentation/widgets/food_bill_entry_dialog.dart';
import 'package:spliqo/presentation/widgets/home_split_cards.dart';
import 'package:spliqo/presentation/widgets/join_room_sheet.dart';
import 'package:spliqo/presentation/widgets/others_category_dialog.dart';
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
        // DEFERRED: Events & Group Trips is gated behind eventsFeatureEnabledProvider.
        if (!ref.read(eventsFeatureEnabledProvider)) {
          SpliqoToast.info(context, AppStrings.eventsComingSoonMessage);
          return;
        }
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

  static const int _kHomeSplitsPreviewLimit = 2;

  Future<void> _openAllSplits(HomeSplitsListKind kind) async {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      await router.push(
        kind == HomeSplitsListKind.active
            ? AppRoutes.activeSplitsAll
            : AppRoutes.draftSplitsAll,
      );
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => HomeSplitsListScreen(kind: kind),
        ),
      );
    }
    _refreshHomeLists();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final draftsAsync = ref.watch(hostDraftSessionsProvider);
    final drafts = draftsAsync.asData?.value ?? const <SessionModel>[];
    final visibleDrafts = drafts.take(_kHomeSplitsPreviewLimit).toList();
    final remainingDraftsCount = drafts.length - visibleDrafts.length;

    final activeAsync = ref.watch(activeSessionsProvider);
    final rawActiveSplits =
        activeAsync.asData?.value ?? const <ActiveSessionSummary>[];
    // Event-linked finalized sessions settle inside their Event Ledger, not standalone Home cards.
    final activeSplits = rawActiveSplits
        .where((s) => !(s.session.eventId != null && s.isFinalized))
        .toList();
    final visibleActiveSplits = activeSplits
        .take(_kHomeSplitsPreviewLimit)
        .toList();
    final remainingActiveCount =
        activeSplits.length - visibleActiveSplits.length;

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
      visibleActiveSplits: visibleActiveSplits,
      remainingActiveCount: remainingActiveCount,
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
              AppLayout.tabHorizontalPadding,
              AppSpacing.lg,
              AppLayout.tabHorizontalPadding,
              108,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayout.maxContentWidth,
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
        HomeDraftSplitCard(
          key: ValueKey('draft_split_card_${visibleDrafts[i].id}'),
          draft: visibleDrafts[i],
          isLoading: _resumingDraftId == visibleDrafts[i].id,
          colors: colors,
          onTap: () => unawaited(_handleResumeDraft(visibleDrafts[i])),
        ),
      ],
      if (remainingDraftsCount > 0) ...[
        const SizedBox(height: AppSpacing.sm),
        _ViewMoreSplitsButton(
          key: const ValueKey('draft_splits_view_more_btn'),
          label: AppStrings.draftSplitsViewMore,
          remainingCount: remainingDraftsCount,
          bgColor: colors.warningSoftBg,
          borderColor: colors.warningBorder,
          fgColor: colors.warningFg,
          solidAccent: colors.actionWarningBg,
          onTap: () => unawaited(_openAllSplits(HomeSplitsListKind.drafts)),
        ),
      ],
    ];
  }

  List<Widget> _buildActiveSplitsSection({
    required ThemeData theme,
    required AppSemanticColors colors,
    required AsyncValue<List<ActiveSessionSummary>> activeAsync,
    required List<ActiveSessionSummary> activeSplits,
    required List<ActiveSessionSummary> visibleActiveSplits,
    required int remainingActiveCount,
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
      else ...[
        for (var i = 0; i < visibleActiveSplits.length; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.sm),
          HomeActiveSplitCard(
            key: ValueKey(
              'active_split_card_${visibleActiveSplits[i].session.id}',
            ),
            summary: visibleActiveSplits[i],
            colors: colors,
            onTap: () =>
                unawaited(_handleActiveSplitTap(visibleActiveSplits[i])),
          ),
        ],
        if (remainingActiveCount > 0) ...[
          const SizedBox(height: AppSpacing.sm),
          _ViewMoreSplitsButton(
            key: const ValueKey('active_splits_view_more_btn'),
            label: AppStrings.activeSplitsViewMore,
            remainingCount: remainingActiveCount,
            bgColor: colors.primarySoftBg,
            borderColor: colors.primaryBorder,
            fgColor: colors.primaryFg,
            solidAccent: colors.actionPrimaryBg,
            onTap: () => unawaited(_openAllSplits(HomeSplitsListKind.active)),
          ),
        ],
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

class _ViewMoreSplitsButton extends StatelessWidget {
  const new({
    required this.label,
    required this.remainingCount,
    required this.bgColor,
    required this.borderColor,
    required this.fgColor,
    required this.solidAccent,
    required this.onTap,
    super.key,
  });

  final String label;
  final int remainingCount;
  final Color bgColor;
  final Color borderColor;
  final Color fgColor;
  final Color solidAccent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Semantics(
      button: true,
      label: '$label, $remainingCount more',
      excludeSemantics: true,
      child: Material(
        color: bgColor,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(color: borderColor, width: 1.2),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedMd,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: solidAccent,
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: Text(
                      '+$remainingCount',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.white,
                        fontWeight: FontWeight.w800,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: solidAccent,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: AppColors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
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
