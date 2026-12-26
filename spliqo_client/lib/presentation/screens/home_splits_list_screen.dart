import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/home_split_cards.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/travel/travel_invite_accept_sheet.dart';
import 'package:spliqo/state/session_providers.dart';

/// Which Home splits list to display on [HomeSplitsListScreen].
enum HomeSplitsListKind { active, drafts }

/// Dedicated full-screen scrollable page displaying all Active Splits or all
/// Draft Splits with pull-to-refresh and stale-while-revalidate updates.
class HomeSplitsListScreen extends ConsumerStatefulWidget {
  const new({required this.kind, super.key});

  final HomeSplitsListKind kind;

  @override
  ConsumerState<HomeSplitsListScreen> createState() =>
      _HomeSplitsListScreenState();
}

class _HomeSplitsListScreenState extends ConsumerState<HomeSplitsListScreen>
    with RouteAware, WidgetsBindingObserver {
  String? _resumingId;
  ModalRoute<void>? _subscribedRoute;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
    _refreshLists();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshLists();
    }
  }

  void _refreshLists() {
    if (!mounted) {
      return;
    }
    if (widget.kind == HomeSplitsListKind.drafts) {
      ref.invalidate(hostDraftSessionsProvider);
    } else {
      ref.invalidate(activeSessionsProvider);
    }
  }

  Future<void> _handleResumeDraft(SessionModel draft) async {
    if (_resumingId != null) {
      return;
    }
    setState(() => _resumingId = draft.id);
    try {
      final fullSession = await ref
          .read(sessionRepositoryProvider)
          .fetchSession(draft.id);
      if (!mounted) {
        return;
      }
      setState(() => _resumingId = null);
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
      _refreshLists();
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _resumingId = null);
      SpliqoToast.error(context, AppStrings.draftSplitsResumeError);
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
      _refreshLists();
      return;
    }

    if (item.isHost &&
        !item.isFinalized &&
        session.status != SessionStatus.reviewing &&
        session.category.isTravel) {
      if (_resumingId != null) {
        return;
      }
      setState(() => _resumingId = session.id);
      try {
        final fullSession = await ref
            .read(sessionRepositoryProvider)
            .fetchSession(session.id);
        if (!mounted) {
          return;
        }
        setState(() => _resumingId = null);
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
        _refreshLists();
      } on Object {
        if (!mounted) {
          return;
        }
        setState(() => _resumingId = null);
        SpliqoToast.error(
          context,
          session.category.isRide
              ? 'Could not open this ride split.'
              : 'Could not open this trip split.',
        );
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
    _refreshLists();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final bottomPadding = MediaQuery.paddingOf(context).bottom + AppSpacing.xl;

    if (widget.kind == HomeSplitsListKind.drafts) {
      final draftsAsync = ref.watch(hostDraftSessionsProvider);
      final drafts = draftsAsync.asData?.value ?? const <SessionModel>[];

      return Scaffold(
        appBar: SpliqoTabHeader(
          title: AppStrings.draftSplitsAllTitle,
          subtitle: '${drafts.length} saved',
        ),
        body: RefreshIndicator(
          color: colors.primaryFg,
          backgroundColor: colors.surface,
          onRefresh: () async {
            ref.invalidate(hostDraftSessionsProvider);
            await ref.read(hostDraftSessionsProvider.future);
          },
          child: _buildDraftsBody(
            theme: theme,
            colors: colors,
            draftsAsync: draftsAsync,
            drafts: drafts,
            bottomPadding: bottomPadding,
          ),
        ),
      );
    }

    final activeAsync = ref.watch(activeSessionsProvider);
    final rawActive =
        activeAsync.asData?.value ?? const <ActiveSessionSummary>[];
    // Event-linked finalized sessions settle inside their Event Ledger, not standalone cards.
    final activeSplits = rawActive
        .where((s) => !(s.session.eventId != null && s.isFinalized))
        .toList();

    return Scaffold(
      appBar: SpliqoTabHeader(
        title: AppStrings.activeSplitsAllTitle,
        subtitle: '${activeSplits.length} live',
      ),
      body: RefreshIndicator(
        color: colors.primaryFg,
        backgroundColor: colors.surface,
        onRefresh: () async {
          ref.invalidate(activeSessionsProvider);
          await ref.read(activeSessionsProvider.future);
        },
        child: _buildActiveBody(
          theme: theme,
          colors: colors,
          activeAsync: activeAsync,
          activeSplits: activeSplits,
          bottomPadding: bottomPadding,
        ),
      ),
    );
  }

  Widget _buildDraftsBody({
    required ThemeData theme,
    required AppSemanticColors colors,
    required AsyncValue<List<SessionModel>> draftsAsync,
    required List<SessionModel> drafts,
    required double bottomPadding,
  }) {
    if (drafts.isEmpty && draftsAsync.isLoading) {
      return Center(child: SpliqoProgressIndicator(color: colors.primaryFg));
    }
    if (drafts.isEmpty && draftsAsync.hasError) {
      return _buildErrorState(
        theme: theme,
        colors: colors,
        message: 'Could not load draft splits.',
      );
    }
    if (drafts.isEmpty) {
      return _buildEmptyState(
        theme: theme,
        colors: colors,
        icon: Icons.edit_note_rounded,
        title: 'No draft splits',
        subtitle: 'Saved drafts you start will appear here.',
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.maxContentWidth),
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            AppLayout.tabHorizontalPadding,
            AppSpacing.md,
            AppLayout.tabHorizontalPadding,
            bottomPadding,
          ),
          itemCount: drafts.length,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (_, index) {
            final draft = drafts[index];
            return HomeDraftSplitCard(
              key: ValueKey('all_draft_split_card_${draft.id}'),
              draft: draft,
              isLoading: _resumingId == draft.id,
              colors: colors,
              onTap: () => unawaited(_handleResumeDraft(draft)),
            );
          },
        ),
      ),
    );
  }

  Widget _buildActiveBody({
    required ThemeData theme,
    required AppSemanticColors colors,
    required AsyncValue<List<ActiveSessionSummary>> activeAsync,
    required List<ActiveSessionSummary> activeSplits,
    required double bottomPadding,
  }) {
    if (activeSplits.isEmpty && activeAsync.isLoading) {
      return Center(child: SpliqoProgressIndicator(color: colors.primaryFg));
    }
    if (activeSplits.isEmpty && activeAsync.hasError) {
      return _buildErrorState(
        theme: theme,
        colors: colors,
        message: 'Could not load active splits.',
      );
    }
    if (activeSplits.isEmpty) {
      return _buildEmptyState(
        theme: theme,
        colors: colors,
        icon: Icons.receipt_long_outlined,
        title: AppStrings.noActiveSessions,
        subtitle: AppStrings.noActiveSessionsSubtitle,
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.maxContentWidth),
        child: ListView.separated(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            AppLayout.tabHorizontalPadding,
            AppSpacing.md,
            AppLayout.tabHorizontalPadding,
            bottomPadding,
          ),
          itemCount: activeSplits.length,
          separatorBuilder: (_, _) => const SizedBox(height: AppSpacing.sm),
          itemBuilder: (_, index) {
            final item = activeSplits[index];
            return HomeActiveSplitCard(
              key: ValueKey('all_active_split_card_${item.session.id}'),
              summary: item,
              colors: colors,
              onTap: () => unawaited(_handleActiveSplitTap(item)),
            );
          },
        ),
      ),
    );
  }

  Widget _buildErrorState({
    required ThemeData theme,
    required AppSemanticColors colors,
    required String message,
  }) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        const SizedBox(height: AppSpacing.xl),
        Container(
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
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              TextButton(
                onPressed: _refreshLists,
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
        ),
      ],
    );
  }

  Widget _buildEmptyState({
    required ThemeData theme,
    required AppSemanticColors colors,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(AppSpacing.lg),
      children: [
        const SizedBox(height: AppSpacing.xl),
        Container(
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
                child: Icon(icon, size: 28, color: colors.primaryFg),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                title,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
