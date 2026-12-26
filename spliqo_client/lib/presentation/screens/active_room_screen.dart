import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/host_review_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/bill_item_tile.dart';
import 'package:spliqo/presentation/widgets/connection_status_pill.dart';
import 'package:spliqo/presentation/widgets/estimated_share_footer.dart';
import 'package:spliqo/presentation/widgets/invite_share_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/participant_status_row.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_qr_code.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/session_providers.dart';

/// Optional route arguments passed when entering [ActiveRoomScreen].
class ActiveRoomRouteArgs {
  const new({this.initialInvite, this.showInviteOnStart = false});

  final SessionInviteModel? initialInvite;
  final bool showInviteOnStart;
}

enum _ItemFilter { all, mine, unclaimed }

/// Screen 2: Active Room & Live Item Selection (Model C Hybrid Experience).
///
/// Adaptive across compact mobile (< 760 dp) and wide tablet/desktop (>= 760 dp):
/// wide layouts place live participants + host QR inline in a right rail while
/// compact layouts present the live InviteShareSheet immediately on start and
/// keep a 1-tap QR button in the header.
class ActiveRoomScreen extends ConsumerStatefulWidget {
  const new({
    required this.sessionId,
    this.initialInvite,
    this.showInviteOnStart = false,
    super.key,
  });

  final String sessionId;
  final SessionInviteModel? initialInvite;
  final bool showInviteOnStart;

  @override
  ConsumerState<ActiveRoomScreen> createState() => _ActiveRoomScreenState();
}

class _ActiveRoomScreenState extends ConsumerState<ActiveRoomScreen>
    with WidgetsBindingObserver {
  _ItemFilter _selectedFilter = _ItemFilter.all;
  bool _hasShownInitialInvite = false;
  bool _hasNavigatedToSettlement = false;
  bool _hasAutoNavigatedToReview = false;
  bool _hasRedirectedToTravel = false;
  bool _hasShownDeletedDialog = false;

  void _scheduleSplitDeletedDialog() {
    if (_hasShownDeletedDialog) {
      return;
    }
    _hasShownDeletedDialog = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final route = ModalRoute.of(context);
      if (route != null && !route.isActive) {
        return;
      }
      unawaited(_showSplitDeletedDialog());
    });
  }

  Future<void> _showSplitDeletedDialog() async {
    final colors = AppSemanticColors.of(context);
    await showSpliqoDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) => SpliqoDialog(
        title: 'Split Deleted',
        icon: Icons.delete_outline_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: Text(
          'The host deleted this split. You will be returned to Home.',
          style: TextStyle(color: colors.textSecondary, height: 1.4),
        ),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              _goToHome();
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandPrimary,
              foregroundColor: AppColors.white,
            ),
            child: const Text(AppStrings.backToHomeCTA),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final invite = widget.initialInvite;
      if (invite != null) {
        ref
            .read(sessionRoomProvider(widget.sessionId).notifier)
            .setInitialInvite(invite);
      }
      _maybeOpenInitialInviteSheet();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(sessionRoomProvider(widget.sessionId).notifier).onAppResumed();
    }
  }

  void _maybeOpenInitialInviteSheet() {
    if (!widget.showInviteOnStart || _hasShownInitialInvite || !mounted) {
      return;
    }
    final width = MediaQuery.sizeOf(context).width;
    if (width >= 760) {
      // Wide screens show the live QR inline in the right rail.
      _hasShownInitialInvite = true;
      return;
    }
    final state = ref.read(sessionRoomProvider(widget.sessionId));
    if (state.session == null) {
      return;
    }
    if (state.isHost && state.session!.status == SessionStatus.active) {
      _hasShownInitialInvite = true;
      unawaited(
        InviteShareSheet.show(
          context,
          sessionId: widget.sessionId,
          sessionTitle: state.session!.title,
          isInitialLaunch: true,
        ),
      );
    }
  }

  void _openInviteSheet(SessionModel session) {
    unawaited(
      InviteShareSheet.show(
        context,
        sessionId: widget.sessionId,
        sessionTitle: session.title,
      ),
    );
  }

  void _goToHome() {
    ref
      ..invalidate(activeSessionsProvider)
      ..invalidate(hostDraftSessionsProvider);
    if (GoRouter.maybeOf(context) != null) {
      context.go(AppRoutes.home);
    } else {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void _openHostReview() {
    if (_hasAutoNavigatedToReview || _hasNavigatedToSettlement) {
      return;
    }
    _hasAutoNavigatedToReview = true;
    replaceSessionRoute(
      context,
      goRoutePath: AppRoutes.review(widget.sessionId),
      fallbackBuilder: (_) => HostReviewScreen(sessionId: widget.sessionId),
    );
  }

  void _openSettlement() {
    if (_hasNavigatedToSettlement) {
      return;
    }
    _hasNavigatedToSettlement = true;
    replaceSessionRoute(
      context,
      goRoutePath: AppRoutes.settle(widget.sessionId),
      fallbackBuilder: (_) => SettlementScreen(sessionId: widget.sessionId),
    );
  }

  List<BillItemModel> _filteredItems(SessionRoomState state) {
    final all = state.session?.items ?? const <BillItemModel>[];
    switch (_selectedFilter) {
      case _ItemFilter.all:
        return all;
      case _ItemFilter.mine:
        return all
            .where((i) => !i.isSharedFee && state.isItemClaimedByMe(i.id))
            .toList();
      case _ItemFilter.unclaimed:
        final claimedIds = state.claims.map((c) => c.itemId).toSet();
        return all
            .where((i) => !i.isSharedFee && !claimedIds.contains(i.id))
            .toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionRoomProvider(widget.sessionId));
    final notifier = ref.read(sessionRoomProvider(widget.sessionId).notifier);
    final colors = AppSemanticColors.of(context);

    // Trigger initial invite sheet once session finishes loading on compact screens.
    ref.listen<SessionRoomState>(sessionRoomProvider(widget.sessionId), (
      prev,
      next,
    ) {
      if (!_hasShownDeletedDialog && next.isDeletedByHost) {
        _scheduleSplitDeletedDialog();
      }
      if (prev?.session == null && next.session != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _maybeOpenInitialInviteSheet();
          }
        });
      }
      if (next.session?.status == SessionStatus.active) {
        _hasAutoNavigatedToReview = false;
      }
      if (prev?.session?.status == SessionStatus.active &&
          next.session?.status == SessionStatus.reviewing &&
          next.isHost &&
          !_hasAutoNavigatedToReview &&
          !_hasNavigatedToSettlement) {
        _hasAutoNavigatedToReview = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          final route = ModalRoute.of(context);
          if (route != null && !route.isActive) {
            return;
          }
          replaceSessionRoute(
            context,
            goRoutePath: AppRoutes.review(widget.sessionId),
            fallbackBuilder: (_) =>
                HostReviewScreen(sessionId: widget.sessionId),
          );
        });
      }
      if (!_hasNavigatedToSettlement &&
          next.session?.status == SessionStatus.finalized) {
        _hasNavigatedToSettlement = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) {
            return;
          }
          final route = ModalRoute.of(context);
          if (route != null && !route.isActive) {
            return;
          }
          replaceSessionRoute(
            context,
            goRoutePath: AppRoutes.settle(widget.sessionId),
            fallbackBuilder: (_) =>
                SettlementScreen(sessionId: widget.sessionId),
          );
        });
      }
    });

    if (!_hasShownDeletedDialog && state.isDeletedByHost) {
      _scheduleSplitDeletedDialog();
    }

    // Defensive isolation: Travel sessions must never render in the Food room.
    final loadedSession = state.session;
    if (!_hasRedirectedToTravel &&
        loadedSession != null &&
        loadedSession.category.isTravel &&
        loadedSession.status != SessionStatus.finalized) {
      _hasRedirectedToTravel = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final route = ModalRoute.of(context);
        if (route != null && !route.isActive) {
          return;
        }
        if (loadedSession.category != SessionCategory.food) {
          replaceWithSessionDestination(
            context,
            sessionDestinationRoute(
              sessionId: widget.sessionId,
              category: loadedSession.category,
              status: loadedSession.status,
              isHost: state.isHost,
              initialSession: loadedSession,
            ),
          );
        }
      });
    }

    // Also handle pre-loaded finalized state on first build (e.g. direct navigation).
    if (!_hasNavigatedToSettlement &&
        state.session?.status == SessionStatus.finalized) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final route = ModalRoute.of(context);
        if (route != null && !route.isActive) {
          return;
        }
        _openSettlement();
      });
    }

    if (state.isLoading && state.session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        body: const SpliqoLoadingState(label: 'Loading split room…'),
      );
    }

    if (state.isRemovedFromSession) {
      return _TerminalStateScaffold(
        icon: Icons.person_off_rounded,
        title: AppStrings.terminalRemovedTitle,
        subtitle: AppStrings.terminalRemovedSubtitle,
        accentFg: colors.warningFg,
        accentBg: colors.warningSoftBg,
        accentBorder: colors.warningBorder,
        onBackHome: _goToHome,
      );
    }

    if (state.isCancelled) {
      return _TerminalStateScaffold(
        icon: Icons.cancel_outlined,
        title: AppStrings.terminalCancelledTitle,
        subtitle: AppStrings.terminalCancelledSubtitle,
        accentFg: colors.errorFg,
        accentBg: colors.errorSoftBg,
        accentBorder: colors.errorBorder,
        onBackHome: _goToHome,
      );
    }

    if (state.session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        appBar: const SpliqoTabHeader(
          title: AppStrings.activeRoomTitle,
          subtitle: 'Session unavailable',
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  state.errorMessage ?? 'Session not found.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.md),
                ElevatedButton(
                  onPressed: _goToHome,
                  child: const Text(AppStrings.backToHomeCTA),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final session = state.session!;
    final isHost = state.isHost;
    final isReviewing = session.status == SessionStatus.reviewing;
    final isActive = session.status == SessionStatus.active;

    final headerTrailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isHost && isActive) ...[
          IconButton(
            icon: const Icon(Icons.lock_clock_outlined),
            tooltip: 'Force Lock Room',
            style: IconButton.styleFrom(
              foregroundColor: colors.warningFg,
              minimumSize: const Size(48, 48),
            ),
            onPressed: (state.isSoloHost || state.isMutatingRoom)
                ? null
                : () => _showForceLockDialog(context, notifier),
          ),
          IconButton(
            key: const ValueKey('active_room_cancel_btn'),
            icon: const Icon(Icons.cancel_outlined),
            tooltip: AppStrings.cancelSplitAction,
            style: IconButton.styleFrom(
              foregroundColor: colors.errorFg,
              minimumSize: const Size(48, 48),
            ),
            onPressed: state.isMutatingRoom
                ? null
                : () => unawaited(_showCancelDialog(context, notifier)),
          ),
        ] else if (isHost && isReviewing) ...[
          IconButton(
            key: const ValueKey('active_room_cancel_btn'),
            icon: const Icon(Icons.cancel_outlined),
            tooltip: AppStrings.cancelSplitAction,
            style: IconButton.styleFrom(
              foregroundColor: colors.errorFg,
              minimumSize: const Size(48, 48),
            ),
            onPressed: state.isMutatingRoom
                ? null
                : () => unawaited(_showCancelDialog(context, notifier)),
          ),
        ] else if (!isHost && isActive)
          IconButton(
            key: const ValueKey('active_room_leave_btn'),
            icon: const Icon(Icons.logout_rounded),
            tooltip: AppStrings.leaveSplitAction,
            style: IconButton.styleFrom(
              foregroundColor: colors.errorFg,
              minimumSize: const Size(48, 48),
            ),
            onPressed: () => unawaited(_showLeaveDialog(context, notifier)),
          ),
      ],
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: session.title,
        titleMaxLines: 2,
        trailing: headerTrailing,
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 760;
          final mainPane = _buildMainPane(
            context: context,
            state: state,
            notifier: notifier,
            session: session,
            isHost: isHost,
            isActive: isActive,
            isReviewing: isReviewing,
            showCompactRoster: !isWide,
          );

          if (!isWide) {
            return mainPane;
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(flex: 3, child: mainPane),
              VerticalDivider(width: 1, thickness: 1, color: colors.border),
              SizedBox(
                width: 340,
                child: _WideRoomSideRail(
                  sessionId: widget.sessionId,
                  state: state,
                  notifier: notifier,
                  onRemoveParticipant: (p) =>
                      _showRemoveParticipantDialog(context, notifier, p),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMainPane({
    required BuildContext context,
    required SessionRoomState state,
    required SessionRoomNotifier notifier,
    required SessionModel session,
    required bool isHost,
    required bool isActive,
    required bool isReviewing,
    required bool showCompactRoster,
  }) {
    final colors = AppSemanticColors.of(context);
    final items = _filteredItems(state);
    final showFilters = session.items.length >= 4;

    return Column(
      children: [
        // Contextual status banners
        if (isHost && isReviewing)
          _StatusBanner(
            icon: Icons.rate_review_outlined,
            fgColor: colors.warningFg,
            bgColor: colors.warningSoftBg,
            borderColor: colors.warningBorder,
            message: 'All participants finished! Proceed to resolve unallocated costs.',
            actionLabel: 'Review Bill',
            onAction: _openHostReview,
          )
        else if (!isHost && isReviewing)
          _StatusBanner(
            icon: Icons.hourglass_top_rounded,
            fgColor: colors.infoFg,
            bgColor: colors.infoSoftBg,
            borderColor: colors.infoBorder,
            message: AppStrings.guestReviewingBanner,
          )
        else if (state.isSoloHost && state.isSelectionCompleted && isActive)
          _StatusBanner(
            icon: Icons.qr_code_rounded,
            fgColor: colors.primaryFg,
            bgColor: colors.primarySoftBg,
            borderColor: colors.primaryBorder,
            message: AppStrings.soloHostCompletedBanner,
            actionLabel: 'Show QR',
            onAction: () => _openInviteSheet(session),
          )
        else if (isHost &&
            state.isSelectionCompleted &&
            isActive &&
            !state.isSoloHost)
          _StatusBanner(
            icon: Icons.hourglass_top_rounded,
            fgColor: colors.warningFg,
            bgColor: colors.warningSoftBg,
            borderColor: colors.warningBorder,
            message: () {
              final remaining =
                  state.participants.length - state.completedParticipantsCount;
              if (remaining <= 0) {
                return 'Everyone has finished! Lock room to review.';
              }
              return remaining == 1
                  ? "You're done! Waiting for 1 other participant."
                  : "You're done! Waiting for $remaining other participants.";
            }(),
            actionLabel: 'Force Lock',
            onAction: state.isMutatingRoom
                ? null
                : () => _showForceLockDialog(context, notifier),
          ),

        // Inline error bar with dismiss
        if (state.errorMessage != null)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs + 2,
            ),
            color: colors.errorSoftBg,
            child: Row(
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 16,
                  color: colors.errorFg,
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: Text(
                    state.errorMessage!,
                    style: TextStyle(
                      color: colors.errorFg,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    size: 16,
                    color: colors.errorFg,
                  ),
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Dismiss',
                  onPressed: notifier.clearError,
                ),
              ],
            ),
          ),

        // Subtle connection warning banner only when offline/reconnecting (never when live).
        if (state.connectionStatus != RealtimeConnectionStatus.live)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs + 2,
            ),
            color: state.connectionStatus == RealtimeConnectionStatus.offline
                ? colors.errorSoftBg
                : colors.warningSoftBg,
            child: Row(
              children: [
                Icon(
                  state.connectionStatus == RealtimeConnectionStatus.offline
                      ? Icons.cloud_off_rounded
                      : Icons.sync_rounded,
                  size: 16,
                  color:
                      state.connectionStatus == RealtimeConnectionStatus.offline
                      ? colors.errorFg
                      : colors.warningFg,
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Expanded(
                  child: Text(
                    state.connectionStatus == RealtimeConnectionStatus.offline
                        ? 'Offline — reconnecting automatically…'
                        : 'Reconnecting live updates…',
                    style: TextStyle(
                      color:
                          state.connectionStatus ==
                              RealtimeConnectionStatus.offline
                          ? colors.errorFg
                          : colors.warningFg,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),

        // Main scrollable dish list + pulse card (live via Realtime)
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: _RoomPulseCard(
                  state: state,
                  session: session,
                  isHost: isHost,
                  isActive: isActive,
                  showRosterButton: showCompactRoster,
                  onOpenQr: () => _openInviteSheet(session),
                  onOpenParticipants: () =>
                      _showParticipantsDialog(context, notifier),
                ),
              ),
              if (showFilters)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.sm,
                      AppSpacing.md,
                      AppSpacing.xs,
                    ),
                    child: _SegmentedFilterBar(
                      selectedFilter: _selectedFilter,
                      allCount: session.items
                          .where((i) => !i.isSharedFee)
                          .length,
                      mineCount: state.myClaimedItemCount,
                      unclaimedCount: state.unclaimedItemsCount,
                      onSelect: (filter) =>
                          setState(() => _selectedFilter = filter),
                    ),
                  ),
                ),
              if (items.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md,
                      AppSpacing.md,
                      AppSpacing.md,
                      AppSpacing.xl,
                    ),
                    child: _EmptyFilterState(
                      filter: _selectedFilter,
                      category: session.category,
                      billMetadata: session.billMetadata,
                      onBrowseAll: () =>
                          setState(() => _selectedFilter = _ItemFilter.all),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                  sliver: SliverList.builder(
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      final isClaimed = state.isItemClaimedByMe(item.id);
                      final claimants = state.getClaimantsForItem(item.id);
                      final myShare = state.mySharePaiseForItem(item);

                      if (item.isSharedFee) {
                        return Container(
                          margin: const EdgeInsets.fromLTRB(
                            AppSpacing.md,
                            AppSpacing.xs,
                            AppSpacing.md,
                            AppSpacing.sm,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.md,
                            vertical: AppSpacing.sm + 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceVariant.withAlpha(140),
                            borderRadius: AppRadius.roundedLg,
                            border: Border.all(color: colors.border),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: colors.infoFg,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color: colors.textPrimary,
                                          ),
                                    ),
                                    Text(
                                      'Shared fee · split equally',
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall
                                          ?.copyWith(
                                            color: colors.textSecondary,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              Text(
                                CurrencyFormatter.formatPaise(item.pricePaise),
                                style: Theme.of(context).textTheme.titleSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: colors.textPrimary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                              ),
                            ],
                          ),
                        );
                      }

                      return BillItemTile(
                        item: item,
                        isClaimedByMe: isClaimed,
                        claimants: claimants,
                        mySharePaise: myShare,
                        currentParticipantId: state.currentParticipantId,
                        isPending: state.pendingItemIds.contains(item.id),
                        isFrozen: state.isSelectionCompleted || isReviewing,
                        onToggleClaim: () =>
                            unawaited(notifier.toggleClaim(item.id)),
                      );
                    },
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: AppSpacing.md)),
            ],
          ),
        ),

        // Sticky Estimated Share Footer
        EstimatedShareFooter(
          estimatedSharePaise: state.estimatedSharePaise,
          myItemsSubtotalPaise: state.myItemsSubtotalPaise,
          myAdjustmentEstimatePaise: state.myAdjustmentEstimatePaise,
          claimedItemCount: state.myClaimedItemCount,
          isCompleted: state.isSelectionCompleted,
          isLoading: state.isMutatingRoom,
          onDoneSelecting: () => unawaited(notifier.completeSelection()),
        ),
      ],
    );
  }

  void _showParticipantsDialog(
    BuildContext context,
    SessionRoomNotifier notifier,
  ) {
    unawaited(
      showModalBottomSheet<void>(
        context: context,
        useSafeArea: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
        builder: (bottomSheetContext) => Consumer(
          builder: (sheetCtx, sheetRef, _) {
            final state = sheetRef.watch(sessionRoomProvider(widget.sessionId));
            final colors = AppSemanticColors.of(sheetCtx);
            final canRemove =
                state.isHost && state.session?.status == SessionStatus.active;

            return SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: AppSpacing.sm),
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.dragHandle,
                        borderRadius: AppRadius.roundedFull,
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      AppSpacing.md + 4,
                      AppSpacing.md,
                      AppSpacing.md + 4,
                      AppSpacing.sm + 4,
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: colors.primarySoftBg,
                            borderRadius: AppRadius.roundedSm,
                            border: Border.all(color: colors.primaryBorder),
                          ),
                          child: Icon(
                            Icons.groups_rounded,
                            size: 20,
                            color: colors.primaryFg,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm + 4),
                        Expanded(
                          child: Text(
                            'Participants',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                              letterSpacing: -0.2,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 2,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: colors.primarySoftBg,
                            borderRadius: AppRadius.roundedFull,
                            border: Border.all(color: colors.primaryBorder),
                          ),
                          child: Text(
                            '${state.participants.length} joined',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: colors.primaryFg,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md + 4,
                        AppSpacing.xs,
                        AppSpacing.md + 4,
                        AppSpacing.sm + 4,
                      ),
                      itemCount: state.participants.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.sm),
                      itemBuilder: (_, index) {
                        final p = state.participants[index];
                        final settlement = state.settlements
                            .cast<SettlementModel?>()
                            .firstWhere(
                              (s) => s?.participantId == p.id,
                              orElse: () => null,
                            );
                        final hasClaims = state.claims.any(
                          (c) => c.participantId == p.id,
                        );

                        return DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.surfaceVariant,
                            borderRadius: AppRadius.roundedLg,
                            border: Border.all(color: colors.border),
                          ),
                          child: ParticipantStatusRow(
                            participant: p,
                            settlement: settlement,
                            hasClaims: hasClaims,
                            isCurrentUser: p.id == state.currentParticipantId,
                            onRemove:
                                canRemove && p.role != ParticipantRole.host
                                ? () {
                                    Navigator.of(bottomSheetContext).pop();
                                    unawaited(
                                      _showRemoveParticipantDialog(
                                        context,
                                        notifier,
                                        p,
                                      ),
                                    );
                                  }
                                : null,
                          ),
                        );
                      },
                    ),
                  ),
                  if (state.isHost &&
                      state.session?.status == SessionStatus.active)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppSpacing.md + 4,
                        AppSpacing.xs,
                        AppSpacing.md + 4,
                        AppSpacing.md,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed:
                                (state.isSoloHost || state.isMutatingRoom)
                                ? null
                                : () {
                                    Navigator.of(bottomSheetContext).pop();
                                    _showForceLockDialog(context, notifier);
                                  },
                            icon: const Icon(
                              Icons.lock_clock_outlined,
                              size: 20,
                            ),
                            label: const Text(
                              'Force Lock Room',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(50),
                              backgroundColor: colors.warningSoftBg,
                              foregroundColor: colors.warningFg,
                              shape: RoundedRectangleBorder(
                                borderRadius: AppRadius.roundedLg,
                                side: BorderSide(color: colors.warningBorder),
                              ),
                            ),
                          ),
                          if (state.isSoloHost) ...[
                            const SizedBox(height: AppSpacing.xs + 2),
                            Text(
                              'Invite at least 1 other person before locking the room.',
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: colors.textMuted),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  void _showForceLockDialog(
    BuildContext context,
    SessionRoomNotifier notifier,
  ) {
    if (ref.read(sessionRoomProvider(widget.sessionId)).isSoloHost) {
      return;
    }
    final colors = AppSemanticColors.of(context);
    var isLocking = false;
    String? errorText;

    unawaited(
      showSpliqoDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (dialogCtx, setDialogState) => PopScope(
            canPop: !isLocking,
            child: SpliqoDialog(
              title: 'Force Lock Room?',
              icon: Icons.lock_outline_rounded,
              iconColor: colors.warningFg,
              iconBgColor: colors.warningSoftBg,
              iconBorderColor: colors.warningBorder,
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Any participants who have not tapped "Done Selecting" will also be marked complete with their currently claimed items. The room will transition to the Reviewing phase.',
                  ),
                  if (errorText != null) ...[
                    const SizedBox(height: AppSpacing.sm + 2),
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.sm + 2),
                      decoration: BoxDecoration(
                        color: colors.errorSoftBg,
                        borderRadius: AppRadius.roundedMd,
                        border: Border.all(color: colors.errorBorder),
                      ),
                      child: Text(
                        errorText!,
                        style: TextStyle(
                          color: colors.errorFg,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                OutlinedButton(
                  onPressed: isLocking ? null : () => Navigator.of(ctx).pop(),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: colors.textPrimary,
                    side: BorderSide(color: colors.borderStrong),
                  ),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colors.actionWarningBg,
                    foregroundColor: AppColors.white,
                    disabledBackgroundColor: colors.actionDisabledBg,
                    disabledForegroundColor: colors.actionDisabledFg,
                  ),
                  onPressed: isLocking
                      ? null
                      : () async {
                          setDialogState(() {
                            isLocking = true;
                            errorText = null;
                          });
                          await notifier.lockRoom();
                          if (!ctx.mounted) {
                            return;
                          }
                          final updated = ref.read(
                            sessionRoomProvider(widget.sessionId),
                          );
                          if (updated.errorMessage != null) {
                            setDialogState(() {
                              isLocking = false;
                              errorText = updated.errorMessage;
                            });
                            return;
                          }
                          if (updated.session?.status ==
                              SessionStatus.reviewing) {
                            _openHostReview();
                          } else {
                            Navigator.of(ctx).pop();
                          }
                        },
                  child: isLocking
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            SpliqoProgressIndicator.compact(
                              size: 16,
                              color: colors.actionDisabledFg,
                            ),
                            const SizedBox(width: AppSpacing.xs + 4),
                            const Flexible(
                              child: Text(
                                'Locking room...',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                        )
                      : const Text('Lock Room', textAlign: TextAlign.center),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showLeaveDialog(
    BuildContext context,
    SessionRoomNotifier notifier,
  ) async {
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (ctx) => SpliqoDialog(
        title: AppStrings.leaveSplitTitle,
        icon: Icons.logout_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: const Text(AppStrings.leaveSplitMessage),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.borderStrong),
            ),
            child: const Text(
              AppStrings.foodBillCancelCTA,
              textAlign: TextAlign.center,
            ),
          ),
          ElevatedButton(
            key: const ValueKey('confirm_leave_split_btn'),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.actionErrorBg,
              foregroundColor: AppColors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              AppStrings.leaveSplitConfirmCTA,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final ok = await notifier.leaveRoom();
    if (!mounted || !ok) {
      return;
    }
    SpliqoToast.info(this.context, AppStrings.leftSplitSnackbar);
    _goToHome();
  }

  Future<void> _showCancelDialog(
    BuildContext context,
    SessionRoomNotifier notifier,
  ) async {
    final colors = AppSemanticColors.of(context);
    var isCancelling = false;
    String? errorText;

    final didCancel = await showSpliqoDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (dialogCtx, setDialogState) => PopScope(
          canPop: !isCancelling,
          child: SpliqoDialog(
            title: AppStrings.cancelSplitTitle,
            icon: Icons.cancel_outlined,
            iconColor: colors.errorFg,
            iconBgColor: colors.errorSoftBg,
            iconBorderColor: colors.errorBorder,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(AppStrings.cancelSplitMessage),
                if (errorText != null) ...[
                  const SizedBox(height: AppSpacing.sm + 2),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.sm + 2),
                    decoration: BoxDecoration(
                      color: colors.errorSoftBg,
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(color: colors.errorBorder),
                    ),
                    child: Text(
                      errorText!,
                      style: TextStyle(
                        color: colors.errorFg,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              OutlinedButton(
                onPressed: isCancelling
                    ? null
                    : () => Navigator.of(ctx).pop(false),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                  foregroundColor: colors.textPrimary,
                  side: BorderSide(color: colors.borderStrong),
                ),
                child: const Text(AppStrings.keepSplitCTA),
              ),
              ElevatedButton(
                key: const ValueKey('confirm_cancel_split_btn'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: colors.actionErrorBg,
                  foregroundColor: AppColors.white,
                  disabledBackgroundColor: colors.actionDisabledBg,
                  disabledForegroundColor: colors.actionDisabledFg,
                ),
                onPressed: isCancelling
                    ? null
                    : () async {
                        setDialogState(() {
                          isCancelling = true;
                          errorText = null;
                        });
                        final ok = await notifier.cancelRoom();
                        if (!ctx.mounted) {
                          return;
                        }
                        if (!ok) {
                          final updated = ref.read(
                            sessionRoomProvider(widget.sessionId),
                          );
                          setDialogState(() {
                            isCancelling = false;
                            errorText =
                                updated.errorMessage ??
                                'Could not cancel split. Please try again.';
                          });
                          return;
                        }
                        Navigator.of(ctx).pop(true);
                      },
                child: isCancelling
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SpliqoProgressIndicator.compact(
                            size: 16,
                            color: colors.actionDisabledFg,
                          ),
                          const SizedBox(width: AppSpacing.xs + 4),
                          const Flexible(
                            child: Text(
                              'Cancelling...',
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ],
                      )
                    : const Text(
                        AppStrings.cancelSplitConfirmCTA,
                        textAlign: TextAlign.center,
                      ),
              ),
            ],
          ),
        ),
      ),
    );
    if (didCancel != true || !mounted) {
      return;
    }
    SpliqoToast.info(this.context, AppStrings.cancelledSplitSnackbar);
    _goToHome();
  }

  Future<void> _showRemoveParticipantDialog(
    BuildContext context,
    SessionRoomNotifier notifier,
    ParticipantModel participant,
  ) async {
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (ctx) => SpliqoDialog(
        title: AppStrings.removeParticipantTitle,
        icon: Icons.person_remove_outlined,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: Text(
          'Remove ${participant.displayName} from this split and release their claimed items?',
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.borderStrong),
            ),
            child: const Text(
              AppStrings.foodBillCancelCTA,
              textAlign: TextAlign.center,
            ),
          ),
          ElevatedButton(
            key: const ValueKey('confirm_remove_participant_btn'),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.actionErrorBg,
              foregroundColor: AppColors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              AppStrings.removeParticipantConfirmCTA,
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final ok = await notifier.removeParticipant(participant.id);
    if (!mounted || !ok) {
      return;
    }
    SpliqoToast.info(this.context, AppStrings.participantRemovedSnackbar);
  }
}

class _RoomPulseCard extends StatelessWidget {
  const new({
    required this.state,
    required this.session,
    required this.isHost,
    required this.isActive,
    required this.showRosterButton,
    required this.onOpenQr,
    required this.onOpenParticipants,
  });

  final SessionRoomState state;
  final SessionModel session;
  final bool isHost;
  final bool isActive;
  final bool showRosterButton;
  final VoidCallback onOpenQr;
  final VoidCallback onOpenParticipants;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final totalItems = session.items.where((i) => !i.isSharedFee).length;
    final claimedItems = state.claimedItemsCount;
    final progress = totalItems > 0 ? claimedItems / totalItems : 0.0;
    final allClaimed = totalItems > 0 && claimedItems == totalItems;
    final terms = SessionTerminology(
      session.category,
      billMetadata: session.billMetadata,
    );

    return Container(
      margin: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _LiveStatusIconBadge(isActive: isActive, colors: colors),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      CurrencyFormatter.formatPaise(session.totalPaise),
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Total bill · Paid by ${state.hostDisplayName}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              if (isHost && isActive)
                FilledButton.tonalIcon(
                  key: const ValueKey('active_room_qr_btn'),
                  onPressed: onOpenQr,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(48, 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm + 4,
                    ),
                    backgroundColor: colors.primarySoftBg,
                    foregroundColor: colors.primaryFg,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadius.roundedMd,
                      side: BorderSide(color: colors.primaryBorder),
                    ),
                  ),
                  icon: const Icon(Icons.qr_code_2_rounded, size: 19),
                  label: const Text(
                    'QR',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
            ],
          ),
          if (showRosterButton) ...[
            const SizedBox(height: AppSpacing.sm + 2),
            InkWell(
              onTap: onOpenParticipants,
              borderRadius: AppRadius.roundedMd,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm + 2,
                  vertical: AppSpacing.xs + 4,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: AppRadius.roundedMd,
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  children: [
                    _AvatarStack(
                      participants: state.participants,
                      colors: colors,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: Text(
                        '${state.participants.length} Participants',
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Text(
                      '${state.completedParticipantsCount}/${state.participants.length} done',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: colors.textMuted,
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (totalItems > 0) ...[
            const SizedBox(height: AppSpacing.sm + 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$claimedItems/$totalItems ${terms.isFood ? 'dishes' : terms.itemPlural} claimed',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: allClaimed
                          ? colors.successFg
                          : colors.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (allClaimed)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs + 2,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: colors.successBadgeBg,
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.celebration_rounded,
                          size: 12,
                          color: colors.successFg,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          AppStrings.allItemsClaimedBadge,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: colors.successFg,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (isHost && state.unallocatedSubtotalPaise > 0)
                  Text(
                    'Unallocated ${CurrencyFormatter.formatPaise(state.unallocatedSubtotalPaise)}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.warningFg,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            SpliqoLinearProgress(
              value: progress,
              height: 7,
              color: allClaimed ? colors.successFg : colors.primaryFg,
            ),
          ],
        ],
      ),
    );
  }
}

class _LiveStatusIconBadge extends StatefulWidget {
  const new({required this.isActive, required this.colors});

  final bool isActive;
  final AppSemanticColors colors;

  @override
  State<_LiveStatusIconBadge> createState() => _LiveStatusIconBadgeState();
}

class _LiveStatusIconBadgeState extends State<_LiveStatusIconBadge>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shouldAnimate =
        widget.isActive && !MediaQuery.disableAnimationsOf(context);
    if (shouldAnimate && _controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1800),
      )..repeat();
    } else if (!shouldAnimate && _controller != null) {
      _controller!.dispose();
      _controller = null;
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.isActive
        ? widget.colors.primarySoftBg
        : widget.colors.warningSoftBg;
    final border = widget.isActive
        ? widget.colors.primaryBorder
        : widget.colors.warningBorder;
    final fg = widget.isActive
        ? widget.colors.primaryFg
        : widget.colors.warningFg;
    final icon = widget.isActive
        ? Icons.sensors_rounded
        : Icons.rate_review_rounded;

    final controller = _controller;
    if (controller == null) {
      return Semantics(
        label: widget.isActive ? 'Live session' : 'Reviewing session',
        image: true,
        child: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: AppRadius.roundedMd,
            border: Border.all(color: border, width: 1.2),
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: widget.colors.surface.withValues(alpha: 0.72),
                  borderRadius: AppRadius.roundedSm,
                ),
              ),
              Icon(icon, size: 22, color: fg),
            ],
          ),
        ),
      );
    }

    return Semantics(
      label: 'Live session',
      image: true,
      child: AnimatedBuilder(
        animation: controller,
        builder: (_, _) {
          final t = controller.value;
          // Expanding broadcast ripple ring + subtle breathing icon scale.
          final ringScale = 0.76 + (0.42 * t);
          final ringOpacity = (1.0 - t).clamp(0.0, 1.0);
          final iconScale = 0.94 + (0.08 * (1.0 - (2.0 * t - 1.0).abs()));

          return SizedBox(
            width: 44,
            height: 44,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Transform.scale(
                  scale: ringScale,
                  child: Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(
                        color: fg.withValues(alpha: 0.45 * ringOpacity),
                        width: 1.8,
                      ),
                    ),
                  ),
                ),
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: AppRadius.roundedMd,
                    border: Border.all(color: border, width: 1.2),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: widget.colors.surface.withValues(alpha: 0.72),
                          borderRadius: AppRadius.roundedSm,
                        ),
                      ),
                      Transform.scale(
                        scale: iconScale,
                        child: Icon(icon, size: 21, color: fg),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _AvatarStack extends StatelessWidget {
  const new({required this.participants, required this.colors});

  final List<ParticipantModel> participants;
  final AppSemanticColors colors;

  @override
  Widget build(BuildContext context) {
    final visible = participants.take(4).toList();
    final overflow = participants.length - visible.length;
    final count = visible.length + (overflow > 0 ? 1 : 0);
    if (count == 0) {
      return const SizedBox.shrink();
    }
    return SizedBox(
      width: (count * 18.0) + 8,
      height: 26,
      child: Stack(
        children: [
          for (var i = 0; i < visible.length; i++)
            Positioned(
              left: i * 18.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.surface, width: 1.5),
                ),
                child: ParticipantAvatar(
                  seed: visible[i].avatarSeed,
                  displayName: visible[i].displayName,
                  isHost: visible[i].role == ParticipantRole.host,
                  radius: 11,
                ),
              ),
            ),
          if (overflow > 0)
            Positioned(
              left: visible.length * 18.0,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.surface, width: 1.5),
                ),
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: colors.primarySoftBg,
                  child: Text(
                    '+$overflow',
                    style: TextStyle(
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                      color: colors.primaryFg,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _WideRoomSideRail extends StatelessWidget {
  const new({
    required this.sessionId,
    required this.state,
    required this.notifier,
    required this.onRemoveParticipant,
  });

  final String sessionId;
  final SessionRoomState state;
  final SessionRoomNotifier notifier;
  final Future<void> Function(ParticipantModel) onRemoveParticipant;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final session = state.session;
    final invite = state.activeInvite;
    final isHostActive =
        state.isHost && session?.status == SessionStatus.active;
    final inviteUrl = invite != null
        ? SpliqoInviteLink.buildDeepLink(invite.inviteToken)
        : null;

    return ColoredBox(
      color: colors.surface,
      child: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: [
          if (isHostActive) ...[
            Container(
              key: const ValueKey('wide_rail_qr_card'),
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colors.surfaceVariant,
                borderRadius: AppRadius.roundedLg,
                border: Border.all(color: colors.primaryBorder),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.qr_code_2_rounded,
                        size: 18,
                        color: colors.primaryFg,
                      ),
                      const SizedBox(width: AppSpacing.xs + 2),
                      Expanded(
                        child: Text(
                          'Table Invite QR',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm + 2),
                  if (inviteUrl != null)
                    SpliqoQrCode(
                      data: inviteUrl,
                      size: 164,
                      semanticsLabel: 'Table invite QR code',
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: () => unawaited(notifier.ensureInvite()),
                      icon: const Icon(Icons.qr_code_rounded, size: 18),
                      label: const Text('Load QR'),
                    ),
                  if (inviteUrl != null) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              unawaited(
                                Clipboard.setData(
                                  ClipboardData(text: inviteUrl),
                                ),
                              );
                              SpliqoToast.success(
                                context,
                                AppStrings.inviteLinkCopied,
                              );
                            },
                            icon: const Icon(Icons.link_rounded, size: 16),
                            label: const Text('Copy'),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs + 2),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => unawaited(
                              SharePlus.instance.share(
                                ShareParams(
                                  text: SpliqoInviteLink.buildShareMessage(
                                    hostName: state.hostDisplayName,
                                    sessionTitle: session?.title ?? 'Split',
                                    inviteUrl: inviteUrl,
                                  ),
                                  subject:
                                      'Spliqo Split Invite: ${session?.title ?? "Split"}',
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.share_rounded, size: 16),
                            label: const Text('Share'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  '${state.participants.length} Participants',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                '${state.completedParticipantsCount}/${state.participants.length} done',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.primaryFg,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          for (final p in state.participants) ...[
            ParticipantStatusRow(
              participant: p,
              settlement: state.settlements.cast<SettlementModel?>().firstWhere(
                (s) => s?.participantId == p.id,
                orElse: () => null,
              ),
              hasClaims: state.claims.any((c) => c.participantId == p.id),
              isCurrentUser: p.id == state.currentParticipantId,
              onRemove: isHostActive && p.role != ParticipantRole.host
                  ? () => unawaited(onRemoveParticipant(p))
                  : null,
            ),
            Divider(height: 1, color: colors.border),
          ],
        ],
      ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const new({
    required this.icon,
    required this.fgColor,
    required this.bgColor,
    required this.borderColor,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color fgColor;
  final Color bgColor;
  final Color borderColor;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(bottom: BorderSide(color: borderColor)),
      ),
      child: Row(
        children: [
          Icon(icon, color: fgColor, size: 20),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              style: TextButton.styleFrom(foregroundColor: fgColor),
              child: Text(actionLabel!),
            ),
        ],
      ),
    );
  }
}

class _SegmentedFilterBar extends StatelessWidget {
  const new({
    required this.selectedFilter,
    required this.allCount,
    required this.mineCount,
    required this.unclaimedCount,
    required this.onSelect,
  });

  final _ItemFilter selectedFilter;
  final int allCount;
  final int mineCount;
  final int unclaimedCount;
  final ValueChanged<_ItemFilter> onSelect;

  Alignment _alignmentFor(_ItemFilter filter) {
    return switch (filter) {
      _ItemFilter.all => Alignment.centerLeft,
      _ItemFilter.mine => Alignment.center,
      _ItemFilter.unclaimed => Alignment.centerRight,
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return Container(
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Stack(
        children: [
          AnimatedAlign(
            alignment: _alignmentFor(selectedFilter),
            duration: duration,
            curve: Curves.easeOutCubic,
            child: FractionallySizedBox(
              widthFactor: 1 / 3,
              heightFactor: 1,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: AppRadius.roundedMd,
                  border: Border.all(
                    color: isDark ? colors.primaryBorder : colors.border,
                  ),
                  boxShadow: isDark ? null : AppShadows.softCard,
                ),
              ),
            ),
          ),
          Row(
            children: [
              Expanded(
                child: _SegmentItem(
                  label: AppStrings.filterAll,
                  count: allCount,
                  selected: selectedFilter == _ItemFilter.all,
                  accentWhenUnselected: false,
                  onTap: () => onSelect(_ItemFilter.all),
                ),
              ),
              Expanded(
                child: _SegmentItem(
                  label: AppStrings.filterMine,
                  count: mineCount,
                  selected: selectedFilter == _ItemFilter.mine,
                  accentWhenUnselected: false,
                  onTap: () => onSelect(_ItemFilter.mine),
                ),
              ),
              Expanded(
                child: _SegmentItem(
                  label: AppStrings.filterUnclaimed,
                  count: unclaimedCount,
                  selected: selectedFilter == _ItemFilter.unclaimed,
                  accentWhenUnselected: unclaimedCount > 0,
                  onTap: () => onSelect(_ItemFilter.unclaimed),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SegmentItem extends StatelessWidget {
  const new({
    required this.label,
    required this.count,
    required this.selected,
    required this.accentWhenUnselected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final bool accentWhenUnselected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final textColor = selected ? colors.textPrimary : colors.textSecondary;
    final badgeBg = selected
        ? (accentWhenUnselected ? colors.warningBadgeBg : colors.primarySoftBg)
        : (accentWhenUnselected ? colors.warningSoftBg : colors.surface);
    final badgeFg = accentWhenUnselected
        ? colors.warningFg
        : (selected ? colors.primaryFg : colors.textMuted);

    return Semantics(
      button: true,
      selected: selected,
      label: '$label, $count',
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: Center(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: textColor,
                  ),
                ),
              ),
              const SizedBox(width: 5),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: AppRadius.roundedFull,
                ),
                child: Text(
                  '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    color: badgeFg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TerminalStateScaffold extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accentFg,
    required this.accentBg,
    required this.accentBorder,
    required this.onBackHome,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accentFg;
  final Color accentBg;
  final Color accentBorder;
  final VoidCallback onBackHome;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.xl),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: accentBg,
                    shape: BoxShape.circle,
                    border: Border.all(color: accentBorder),
                  ),
                  child: Icon(icon, size: 36, color: accentFg),
                ),
                const SizedBox(height: AppSpacing.lg),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs + 2),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: AppSpacing.xl),
                ElevatedButton.icon(
                  onPressed: onBackHome,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(200, 50),
                  ),
                  icon: const Icon(Icons.home_rounded),
                  label: const Text(AppStrings.backToHomeCTA),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyFilterState extends StatelessWidget {
  const new({
    required this.filter,
    required this.onBrowseAll,
    this.category = SessionCategory.food,
    this.billMetadata = const <String, String>{},
  });

  final _ItemFilter filter;
  final VoidCallback onBrowseAll;
  final SessionCategory category;
  final Map<String, String> billMetadata;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isMine = filter == _ItemFilter.mine;
    final terms = SessionTerminology(category, billMetadata: billMetadata);

    final accentFg = isMine ? colors.primaryFg : colors.successFg;
    final accentBg = isMine ? colors.primarySoftBg : colors.successSoftBg;
    final accentBorder = isMine ? colors.primaryBorder : colors.successBorder;
    final title = isMine
        ? (terms.isFood
              ? 'No dishes claimed yet'
              : 'No ${terms.itemPlural} claimed yet')
        : (terms.isFood
              ? AppStrings.emptyFilterUnclaimed
              : 'Every ${terms.itemSingular} has been claimed!');
    final subtitle = isMine
        ? (terms.isFood
              ? AppStrings.emptyFilterMine
              : 'Tap ${terms.itemPlural} to claim them.')
        : 'Nothing left unallocated on this bill.';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.xl,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedXl,
        border: Border.all(color: accentBorder),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  color: accentBg,
                  shape: BoxShape.circle,
                  border: Border.all(color: accentBorder),
                ),
                child: Icon(
                  isMine
                      ? (terms.isFood
                            ? Icons.restaurant_menu_rounded
                            : terms.itemIcon)
                      : (terms.isFood
                            ? Icons.dinner_dining_rounded
                            : terms.itemIcon),
                  size: 28,
                  color: accentFg,
                ),
              ),
              if (!isMine)
                Positioned(
                  right: -2,
                  bottom: -2,
                  child: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: colors.surface,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: Icon(
                      Icons.check_circle_rounded,
                      size: 20,
                      color: colors.successFg,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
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
          if (isMine) ...[
            const SizedBox(height: AppSpacing.md),
            TextButton.icon(
              onPressed: onBrowseAll,
              style: TextButton.styleFrom(
                foregroundColor: colors.primaryFg,
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
              ),
              icon: const Icon(Icons.list_alt_rounded, size: 18),
              label: Text(
                'Browse all ${terms.isFood ? 'dishes' : terms.itemPlural}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
