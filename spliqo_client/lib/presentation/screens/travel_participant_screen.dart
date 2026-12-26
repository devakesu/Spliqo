import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/cancelled_session_scaffold.dart';
import 'package:spliqo/presentation/widgets/connection_status_pill.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/session_providers.dart';

/// Dedicated participant screen for Travel (Bus / Metro / Train) splits.
///
/// Separate from the Food `ActiveRoomScreen` so Travel travellers see:
/// - Assigned tickets (`host_assigned` locked vs `self` removable)
/// - Available unclaimed tickets to select (when `status == active`)
/// - Calm real-time waiting state while the host adds or assigns tickets
/// - Reviewing banner before auto-advancing to [SettlementScreen]
class TravelParticipantScreen extends ConsumerStatefulWidget {
  const new({required this.sessionId, super.key});

  final String sessionId;

  @override
  ConsumerState<TravelParticipantScreen> createState() =>
      _TravelParticipantScreenState();
}

class _TravelParticipantScreenState
    extends ConsumerState<TravelParticipantScreen>
    with WidgetsBindingObserver {
  bool _hasNavigatedToSettlement = false;
  bool _hasShownDeletedDialog = false;
  bool _hasRedirectedForFlow = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
          'The host deleted this trip split. You will be returned to Home.',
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

  Future<void> _confirmLeave(SessionRoomNotifier notifier) async {
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: AppStrings.leaveSplitTitle,
        icon: Icons.logout_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: Text(
          AppStrings.leaveSplitMessage,
          style: TextStyle(color: colors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text(AppStrings.keepSplitCTA),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: colors.actionErrorBg,
              foregroundColor: AppColors.white,
            ),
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
    if (!mounted) {
      return;
    }
    if (ok) {
      SpliqoToast.info(context, AppStrings.leftSplitSnackbar);
      _goToHome();
    } else {
      SpliqoToast.error(context, 'Could not leave this trip right now.');
    }
  }

  Future<void> _confirmCompleteSelection(SessionRoomNotifier notifier) async {
    unawaited(HapticFeedbackService.impact());
    await notifier.completeSelection();
    if (!mounted) {
      return;
    }
    final updated = ref.read(sessionRoomProvider(widget.sessionId));
    if (updated.errorMessage == null) {
      SpliqoToast.success(context, 'Ticket confirmed! Waiting for host.');
    } else {
      SpliqoToast.error(
        context,
        'Could not confirm your ticket selection. Please try again.',
      );
    }
  }

  String _subtitleFor(SessionModel session) {
    final transitType = session.billMetadata['transit_type'];
    if (transitType == 'train') {
      return 'Train Split';
    }
    if (transitType == 'bus_metro') {
      return 'Bus / Metro Split';
    }
    return 'Travel Split';
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionRoomProvider(widget.sessionId));
    final notifier = ref.read(sessionRoomProvider(widget.sessionId).notifier);
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    ref.listen<SessionRoomState>(sessionRoomProvider(widget.sessionId), (
      prev,
      next,
    ) {
      if (!_hasShownDeletedDialog && next.isDeletedByHost) {
        _scheduleSplitDeletedDialog();
      }
      if (!_hasNavigatedToSettlement &&
          next.session?.status == SessionStatus.finalized) {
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
    });

    if (!_hasShownDeletedDialog && state.isDeletedByHost) {
      _scheduleSplitDeletedDialog();
    }

    final currentSession = state.session;
    if (!_hasRedirectedForFlow &&
        currentSession != null &&
        currentSession.status != SessionStatus.finalized &&
        (currentSession.category != SessionCategory.travelTransit ||
            (state.isHost &&
                (currentSession.status == SessionStatus.active ||
                    currentSession.status == SessionStatus.reviewing)))) {
      _hasRedirectedForFlow = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        final route = ModalRoute.of(context);
        if (route != null && !route.isActive) {
          return;
        }
        replaceWithSessionDestination(
          context,
          sessionDestinationRoute(
            sessionId: widget.sessionId,
            category: currentSession.category,
            status: currentSession.status,
            isHost: state.isHost,
            initialSession: currentSession,
          ),
        );
      });
    }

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
        body: const SpliqoLoadingState(label: 'Loading trip split…'),
      );
    }

    if (state.isCancelled && !state.isRemovedFromSession) {
      return CancelledSessionScaffold(state: state, onBackHome: _goToHome);
    }

    if (state.isRemovedFromSession) {
      final isRemoved = state.isRemovedFromSession;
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
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      color: isRemoved
                          ? colors.warningSoftBg
                          : colors.errorSoftBg,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isRemoved
                            ? colors.warningBorder
                            : colors.errorBorder,
                      ),
                    ),
                    child: Icon(
                      isRemoved
                          ? Icons.person_off_rounded
                          : Icons.cancel_outlined,
                      size: 30,
                      color: isRemoved ? colors.warningFg : colors.errorFg,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    isRemoved
                        ? AppStrings.terminalRemovedTitle
                        : AppStrings.terminalCancelledTitle,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    isRemoved
                        ? AppStrings.terminalRemovedSubtitle
                        : AppStrings.terminalCancelledSubtitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  ElevatedButton(
                    onPressed: _goToHome,
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size(180, 48),
                    ),
                    child: const Text(AppStrings.backToHomeCTA),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final session = state.session;
    if (session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        appBar: const SpliqoTabHeader(
          title: 'Trip Split',
          subtitle: 'Unavailable',
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  state.errorMessage ?? 'Trip not found.',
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

    final myId = state.currentParticipantId;
    final isActive = session.status == SessionStatus.active;
    final isReviewing = session.status == SessionStatus.reviewing;
    final isCompleted = state.isSelectionCompleted;

    final ticketItems = session.items.where((i) => !i.isSharedFee).toList();
    final sharedFeeItems = session.items.where((i) => i.isSharedFee).toList();

    final claimsByItem = <String, List<ClaimModel>>{};
    for (final c in state.claims) {
      (claimsByItem[c.itemId] ??= <ClaimModel>[]).add(c);
    }

    final myTickets = <BillItemModel>[];
    final availableTickets = <BillItemModel>[];
    final otherTickets = <BillItemModel>[];

    for (final item in ticketItems) {
      final itemClaims = claimsByItem[item.id] ?? const <ClaimModel>[];
      final mine =
          myId != null && itemClaims.any((c) => c.participantId == myId);
      if (mine) {
        myTickets.add(item);
      } else if (itemClaims.isEmpty) {
        availableTickets.add(item);
      } else {
        otherTickets.add(item);
      }
    }

    final adjustmentsPaise =
        session.taxPaise +
        session.serviceChargePaise -
        session.discountPaise +
        session.roundOffPaise;
    final hasSharedFees = sharedFeeItems.isNotEmpty || adjustmentsPaise != 0;
    var mySharedFeeSumPaise = 0;
    for (final fee in sharedFeeItems) {
      mySharedFeeSumPaise += state.mySharePaiseForItem(fee) ?? 0;
    }
    var myTicketFareSumPaise = 0;
    for (final ticket in myTickets) {
      myTicketFareSumPaise += state.mySharePaiseForItem(ticket) ?? 0;
    }
    final myAdjustmentPaise = state.myAdjustmentEstimatePaise;
    final myOtherChargesPaise = mySharedFeeSumPaise + myAdjustmentPaise;

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: session.title,
        subtitle: _subtitleFor(session),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConnectionStatusPill(
              status: state.connectionStatus,
              liveLabel: isReviewing ? 'Reviewing' : 'Assigning',
              isWarningTone: isReviewing,
            ),
            if (isActive && !state.isHost)
              IconButton(
                tooltip: AppStrings.leaveSplitAction,
                onPressed: state.isMutatingRoom
                    ? null
                    : () => unawaited(_confirmLeave(notifier)),
                style: IconButton.styleFrom(
                  foregroundColor: colors.errorFg,
                  minimumSize: const Size(48, 48),
                ),
                icon: const Icon(Icons.logout_rounded, size: 20),
              ),
          ],
        ),
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            color: colors.infoFg,
            backgroundColor: colors.surface,
            onRefresh: notifier.refresh,
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayout.maxContentWidth,
                ),
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(
                    AppLayout.pageHorizontalPadding,
                    AppSpacing.md,
                    AppLayout.pageHorizontalPadding,
                    148,
                  ),
                  children: [
                    _buildHeroBanner(
                      theme: theme,
                      colors: colors,
                      hostName: state.hostDisplayName,
                      isReviewing: isReviewing,
                      hasMyTickets: myTickets.isNotEmpty,
                      hasAvailableTickets: availableTickets.isNotEmpty,
                      isCompleted: isCompleted,
                      animate: !disableAnimations,
                    ),
                    const SizedBox(height: AppSpacing.md + 2),

                    // 1. Your Assigned Ticket(s)
                    if (myTickets.isNotEmpty) ...[
                      _sectionHeader(
                        theme,
                        colors,
                        'Your Tickets (${myTickets.length})',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      for (final item in myTickets) ...[
                        _MyTicketCard(
                          item: item,
                          isHostAssigned: (claimsByItem[item.id] ?? const [])
                              .any(
                                (c) =>
                                    c.participantId == myId &&
                                    c.source == ClaimSource.hostAssigned,
                              ),
                          canUnclaim: isActive && !isCompleted,
                          isPending: state.pendingItemIds.contains(item.id),
                          onUnclaim: () {
                            unawaited(HapticFeedbackService.selection());
                            unawaited(notifier.toggleClaim(item.id));
                          },
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      const SizedBox(height: AppSpacing.sm),
                    ],

                    // 2. Available Tickets to Select
                    if (isActive &&
                        !isCompleted &&
                        availableTickets.isNotEmpty) ...[
                      _sectionHeader(
                        theme,
                        colors,
                        'Available Tickets (${availableTickets.length})',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      for (final item in availableTickets) ...[
                        _AvailableTicketCard(
                          item: item,
                          isPending: state.pendingItemIds.contains(item.id),
                          onSelect: () {
                            unawaited(HapticFeedbackService.selection());
                            unawaited(notifier.toggleClaim(item.id));
                          },
                        ),
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      const SizedBox(height: AppSpacing.sm),
                    ],

                    // 3. Other Tickets (already claimed by someone else)
                    if (otherTickets.isNotEmpty) ...[
                      _sectionHeader(
                        theme,
                        colors,
                        'Other Tickets (${otherTickets.length})',
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: AppRadius.roundedLg,
                          border: Border.all(color: colors.border),
                        ),
                        child: Column(
                          children: [
                            for (var i = 0; i < otherTickets.length; i++) ...[
                              if (i > 0)
                                Divider(height: 1, color: colors.border),
                              _OtherTicketRow(
                                item: otherTickets[i],
                                claimants: state.getClaimantsForItem(
                                  otherTickets[i].id,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],

                    // 4. Shared Fees & Charges (read-only with participant's estimated share)
                    if (hasSharedFees) ...[
                      _sectionHeader(theme, colors, 'Shared Fees & Charges'),
                      const SizedBox(height: AppSpacing.sm),
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: AppRadius.roundedLg,
                          border: Border.all(color: colors.border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < sharedFeeItems.length; i++) ...[
                              if (i > 0) const SizedBox(height: AppSpacing.sm),
                              Builder(
                                builder: (_) {
                                  final fee = sharedFeeItems[i];
                                  final claimantCount = state
                                      .getClaimantsForItem(fee.id)
                                      .length;
                                  final subtitle = claimantCount > 0
                                      ? 'Trip total (split equally by $claimantCount)'
                                      : 'Trip total (split equally across holders)';
                                  return _ChargeBreakdownRow(
                                    label: fee.name,
                                    subtitle: subtitle,
                                    valueText: CurrencyFormatter.formatPaise(
                                      fee.pricePaise,
                                    ),
                                    valueColor: colors.textSecondary,
                                  );
                                },
                              ),
                            ],
                            if (session.serviceChargePaise > 0) ...[
                              if (sharedFeeItems.isNotEmpty)
                                const SizedBox(height: AppSpacing.sm),
                              _ChargeBreakdownRow(
                                label: 'PG / Convenience Fee',
                                subtitle: 'Trip total (split proportionally)',
                                valueText: CurrencyFormatter.formatPaise(
                                  session.serviceChargePaise,
                                ),
                                valueColor: colors.textSecondary,
                              ),
                            ],
                            if (session.taxPaise > 0) ...[
                              if (sharedFeeItems.isNotEmpty ||
                                  session.serviceChargePaise > 0)
                                const SizedBox(height: AppSpacing.sm),
                              _ChargeBreakdownRow(
                                label: 'GST / Tax',
                                subtitle: 'Trip total (split proportionally)',
                                valueText: CurrencyFormatter.formatPaise(
                                  session.taxPaise,
                                ),
                                valueColor: colors.textSecondary,
                              ),
                            ],
                            if (session.discountPaise > 0) ...[
                              if (sharedFeeItems.isNotEmpty ||
                                  session.serviceChargePaise > 0 ||
                                  session.taxPaise > 0)
                                const SizedBox(height: AppSpacing.sm),
                              _ChargeBreakdownRow(
                                label: 'Discount',
                                subtitle: 'Trip total (applied proportionally)',
                                valueText:
                                    '-${CurrencyFormatter.formatPaise(session.discountPaise)}',
                                valueColor: colors.successFg,
                              ),
                            ],
                            if (session.roundOffPaise != 0) ...[
                              if (sharedFeeItems.isNotEmpty ||
                                  session.serviceChargePaise > 0 ||
                                  session.taxPaise > 0 ||
                                  session.discountPaise > 0)
                                const SizedBox(height: AppSpacing.sm),
                              _ChargeBreakdownRow(
                                label: 'Round off',
                                subtitle: 'Trip total',
                                valueText: _formatSignedPaise(
                                  session.roundOffPaise,
                                ),
                                valueColor: colors.textSecondary,
                              ),
                            ],
                            if (myTickets.isNotEmpty ||
                                mySharedFeeSumPaise > 0) ...[
                              const SizedBox(height: AppSpacing.sm + 2),
                              Divider(height: 1, color: colors.border),
                              const SizedBox(height: AppSpacing.sm + 2),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      'Your other charges (${AppStrings.estimatedTag})',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.textPrimary,
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                  ),
                                  Text(
                                    _formatSignedPaise(myOtherChargesPaise),
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: myOtherChargesPaise < 0
                                          ? colors.successFg
                                          : colors.infoFg,
                                      fontWeight: FontWeight.w900,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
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

                    // 5. Travellers strip
                    _sectionHeader(
                      theme,
                      colors,
                      'Travellers (${state.participants.length})',
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.xs + 2,
                      runSpacing: AppSpacing.xs + 2,
                      children: [
                        for (final p in state.participants)
                          Container(
                            padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
                            decoration: BoxDecoration(
                              color: p.id == myId
                                  ? colors.infoSoftBg
                                  : colors.surface,
                              borderRadius: AppRadius.roundedFull,
                              border: Border.all(
                                color: p.id == myId
                                    ? colors.infoBorder
                                    : colors.border,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                ParticipantAvatar(
                                  seed: p.avatarSeed,
                                  displayName: p.displayName,
                                  isHost: p.role == ParticipantRole.host,
                                  radius: 12,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  p.id == myId
                                      ? '${p.displayName} (You)'
                                      : p.displayName,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: colors.textPrimary,
                                  ),
                                ),
                                if (p.role == ParticipantRole.host) ...[
                                  const SizedBox(width: 4),
                                  Text(
                                    '· Host',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: colors.warningFg,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Sticky Estimated Share Footer
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildFooterDock(
              theme: theme,
              colors: colors,
              state: state,
              notifier: notifier,
              isActive: isActive,
              isCompleted: isCompleted,
              hasMyTickets: myTickets.isNotEmpty,
              myTicketFareSumPaise: myTicketFareSumPaise,
              myOtherChargesPaise: myOtherChargesPaise,
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionHeader(
    ThemeData theme,
    AppSemanticColors colors,
    String text,
  ) {
    return Text(
      text,
      style: theme.textTheme.titleSmall?.copyWith(
        fontWeight: FontWeight.w800,
        color: colors.textPrimary,
      ),
    );
  }

  Widget _buildHeroBanner({
    required ThemeData theme,
    required AppSemanticColors colors,
    required String hostName,
    required bool isReviewing,
    required bool hasMyTickets,
    required bool hasAvailableTickets,
    required bool isCompleted,
    required bool animate,
  }) {
    final Color bg;
    final Color border;
    final Color fg;
    final IconData icon;
    final String title;
    final String subtitle;

    if (isReviewing) {
      bg = colors.warningSoftBg;
      border = colors.warningBorder;
      fg = colors.warningFg;
      icon = Icons.rate_review_outlined;
      title = 'Host is finalising the split';
      subtitle =
          '$hostName is reviewing ticket assignments. Your final amount will appear here automatically.';
    } else if (hasMyTickets && isCompleted) {
      bg = colors.successSoftBg;
      border = colors.successBorder;
      fg = colors.successFg;
      icon = Icons.check_circle_rounded;
      title = 'Ticket confirmed';
      subtitle =
          'Waiting for $hostName to finalise the split so you can settle.';
    } else if (hasMyTickets) {
      bg = colors.primarySoftBg;
      border = colors.primaryBorder;
      fg = colors.primaryFg;
      icon = Icons.confirmation_number_rounded;
      title = 'Your ticket is ready';
      subtitle =
          'Review your ticket below and confirm when you are ready for $hostName to finalise.';
    } else if (hasAvailableTickets) {
      bg = colors.infoSoftBg;
      border = colors.infoBorder;
      fg = colors.infoFg;
      icon = Icons.touch_app_rounded;
      title = 'Select your ticket';
      subtitle =
          'Pick your ticket from the available list below, or wait for $hostName to assign one.';
    } else {
      bg = colors.infoSoftBg;
      border = colors.infoBorder;
      fg = colors.infoFg;
      icon = Icons.hourglass_top_rounded;
      title = AppStrings.travelParticipantWaitingTitle;
      subtitle =
          'You are in the trip! Waiting for $hostName to add remaining tickets and assign yours.';
    }

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: AppRadius.roundedMd,
              border: Border.all(color: border),
            ),
            child: Icon(icon, color: fg, size: 21),
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                    ),
                    if (!hasMyTickets &&
                        !hasAvailableTickets &&
                        !isReviewing) ...[
                      const SizedBox(width: 8),
                      _WaitingPulseDot(color: fg, animate: animate),
                    ],
                  ],
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textPrimary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFooterDock({
    required ThemeData theme,
    required AppSemanticColors colors,
    required SessionRoomState state,
    required SessionRoomNotifier notifier,
    required bool isActive,
    required bool isCompleted,
    required bool hasMyTickets,
    required int myTicketFareSumPaise,
    required int myOtherChargesPaise,
  }) {
    final canConfirm = isActive && !isCompleted && hasMyTickets;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
        boxShadow: AppShadows.floatingSurface,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm + 2,
            AppSpacing.md,
            AppSpacing.sm + 4,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: colors.infoSoftBg,
                            borderRadius: AppRadius.roundedFull,
                            border: Border.all(color: colors.infoBorder),
                          ),
                          child: Text(
                            AppStrings.estimatedTag,
                            style: TextStyle(
                              color: colors.infoFg,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    AnimatedPaiseCounter(
                      amountPaise: state.estimatedSharePaise,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: colors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    if (hasMyTickets && myOtherChargesPaise != 0) ...[
                      const SizedBox(height: 2),
                      Text(
                        'Fares ${CurrencyFormatter.formatPaise(myTicketFareSumPaise)} '
                        '${myOtherChargesPaise < 0 ? '−' : '+'} '
                        'charges ${CurrencyFormatter.formatPaise(myOtherChargesPaise.abs())}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              if (canConfirm)
                FilledButton.icon(
                  onPressed: state.isMutatingRoom
                      ? null
                      : () => unawaited(_confirmCompleteSelection(notifier)),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 48),
                    backgroundColor: AppColors.brandPrimary,
                    foregroundColor: AppColors.white,
                    shape: const RoundedRectangleBorder(
                      borderRadius: AppRadius.roundedLg,
                    ),
                  ),
                  icon: const Icon(Icons.check_rounded, size: 19),
                  label: const Text(
                    'Confirm Ticket',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                )
              else if (isCompleted)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.md,
                    vertical: AppSpacing.sm + 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.successSoftBg,
                    borderRadius: AppRadius.roundedFull,
                    border: Border.all(color: colors.successBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        size: 16,
                        color: colors.successFg,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Ready',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.successFg,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MyTicketCard extends StatelessWidget {
  const new({
    required this.item,
    required this.isHostAssigned,
    required this.canUnclaim,
    required this.isPending,
    required this.onUnclaim,
  });

  final BillItemModel item;
  final bool isHostAssigned;
  final bool canUnclaim;
  final bool isPending;
  final VoidCallback onUnclaim;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final formatted = _formatParticipantTicketTitle(item);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.primaryBorder, width: 1.2),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colors.primarySoftBg,
              borderRadius: AppRadius.roundedMd,
            ),
            child: Icon(
              formatted.hasRoute
                  ? Icons.route_rounded
                  : Icons.confirmation_number_outlined,
              color: colors.primaryFg,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatted.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isHostAssigned
                        ? colors.warningSoftBg
                        : colors.infoSoftBg,
                    borderRadius: AppRadius.roundedFull,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isHostAssigned
                            ? Icons.lock_outline_rounded
                            : Icons.check_rounded,
                        size: 12,
                        color: isHostAssigned
                            ? colors.warningFg
                            : colors.infoFg,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        isHostAssigned ? 'Assigned by Host' : 'Selected by You',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: isHostAssigned
                              ? colors.warningFg
                              : colors.infoFg,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                CurrencyFormatter.formatPaise(item.pricePaise),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (!isHostAssigned && canUnclaim)
                TextButton(
                  onPressed: isPending ? null : onUnclaim,
                  style: TextButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    minimumSize: const Size(48, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    foregroundColor: colors.errorFg,
                  ),
                  child: const Text(
                    'Release',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AvailableTicketCard extends StatelessWidget {
  const new({
    required this.item,
    required this.isPending,
    required this.onSelect,
  });

  final BillItemModel item;
  final bool isPending;
  final VoidCallback onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final formatted = _formatParticipantTicketTitle(item);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: colors.infoSoftBg,
              borderRadius: AppRadius.roundedMd,
            ),
            child: Icon(
              formatted.hasRoute
                  ? Icons.route_rounded
                  : Icons.confirmation_number_outlined,
              color: colors.infoFg,
              size: 20,
            ),
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatted.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  CurrencyFormatter.formatPaise(item.pricePaise),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          FilledButton.tonal(
            onPressed: isPending ? null : onSelect,
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 42),
              backgroundColor: colors.infoSoftBg,
              foregroundColor: colors.infoFg,
              shape: RoundedRectangleBorder(
                borderRadius: AppRadius.roundedMd,
                side: BorderSide(color: colors.infoBorder),
              ),
            ),
            child: isPending
                ? SpliqoProgressIndicator.compact(
                    size: 16,
                    color: colors.infoFg,
                  )
                : const Text(
                    'Select Ticket',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
          ),
        ],
      ),
    );
  }
}

class _OtherTicketRow extends StatelessWidget {
  const new({required this.item, required this.claimants});

  final BillItemModel item;
  final List<ParticipantModel> claimants;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final formatted = _formatParticipantTicketTitle(item);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 2,
      ),
      child: Row(
        children: [
          Icon(
            formatted.hasRoute
                ? Icons.route_rounded
                : Icons.confirmation_number_outlined,
            size: 18,
            color: colors.textMuted,
          ),
          const SizedBox(width: AppSpacing.sm + 2),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  formatted.title,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                if (claimants.isNotEmpty)
                  Text(
                    claimants.map((c) => c.displayName).join(', '),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
          Text(
            CurrencyFormatter.formatPaise(item.pricePaise),
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

final RegExp _legacyTicketRouteRe = RegExp(
  r'^(person|passenger|pax|adult|child|traveller|traveler|ticket|unnamed|unknown)(\s*#?\s*\d*)?\s*\(([^)]+)\)$',
  caseSensitive: false,
);
final RegExp _legacyTicketOnlyRe = RegExp(
  r'^(person|passenger|pax|adult|child|traveller|traveler|ticket|unnamed|unknown)(\s*#?\s*\d*)$',
  caseSensitive: false,
);

/// Formats a travel ticket title for participants matching the host view:
/// prefers `boarding → destination` directly (stripping legacy `Ticket N (...)`
/// prefixes) and falls back to fare when no route is present.
({String title, bool hasRoute}) _formatParticipantTicketTitle(
  BillItemModel item,
) {
  final raw = item.name.trim();
  final routeMatch = _legacyTicketRouteRe.firstMatch(raw);
  final String title;
  if (routeMatch != null) {
    title = routeMatch.group(3)!.trim();
  } else if (raw.isEmpty || _legacyTicketOnlyRe.hasMatch(raw)) {
    title = '${CurrencyFormatter.formatPaise(item.pricePaise)} Fare';
  } else {
    title = raw;
  }
  return (title: title, hasRoute: title.contains('→'));
}

String _formatSignedPaise(int paise) {
  if (paise < 0) {
    return '-${CurrencyFormatter.formatPaise(paise.abs())}';
  }
  if (paise > 0) {
    return '+${CurrencyFormatter.formatPaise(paise)}';
  }
  return CurrencyFormatter.formatPaise(0);
}

class _ChargeBreakdownRow extends StatelessWidget {
  const new({
    required this.label,
    required this.subtitle,
    required this.valueText,
    required this.valueColor,
  });

  final String label;
  final String subtitle;
  final String valueText;
  final Color valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                subtitle,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Text(
          valueText,
          style: theme.textTheme.bodySmall?.copyWith(
            color: valueColor,
            fontWeight: FontWeight.w800,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _WaitingPulseDot extends StatefulWidget {
  const new({required this.color, required this.animate});

  final Color color;
  final bool animate;

  @override
  State<_WaitingPulseDot> createState() => _WaitingPulseDotState();
}

class _WaitingPulseDotState extends State<_WaitingPulseDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      )..repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null) {
      return Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      );
    }
    return AnimatedBuilder(
      animation: _controller!,
      builder: (_, _) => Container(
        width: 8,
        height: 8,
        decoration: BoxDecoration(
          color: widget.color.withValues(
            alpha: 0.45 + 0.55 * _controller!.value,
          ),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}
