import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/travel/ride_segment_calculator.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/connection_status_pill.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/session_providers.dart';

/// Dedicated participant screen for **Auto / Taxi / Self-Drive Fuel** rides.
///
/// Riders choose **Full Ride** or **Select Stops** (`Boarded at` → `Dropped at`)
/// while seeing each route leg's distance, riders, and their live **Estimated**
/// share (legs + proportional tolls/other/GST/discounts).
class TravelRideParticipantScreen extends ConsumerStatefulWidget {
  const new({required this.sessionId, super.key});

  final String sessionId;

  @override
  ConsumerState<TravelRideParticipantScreen> createState() =>
      _TravelRideParticipantScreenState();
}

class _TravelRideParticipantScreenState
    extends ConsumerState<TravelRideParticipantScreen>
    with WidgetsBindingObserver {
  bool _hasNavigatedToSettlement = false;
  bool _hasShownDeletedDialog = false;
  bool _customStopsMode = false;
  int _boardIdx = 0;
  int _dropIdx = 1;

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
          'The host deleted this ride split. You will be returned to Home.',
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
              backgroundColor: AppColors.errorRed,
              foregroundColor: AppColors.white,
            ),
            child: const Text(AppStrings.leaveSplitConfirmCTA),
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
      SpliqoToast.error(context, 'Could not leave this ride right now.');
    }
  }

  Future<void> _applyRange({
    required SessionRoomNotifier notifier,
    required List<BillItemModel> legs,
    required int boardIdx,
    required int dropIdx,
  }) async {
    final maxIdx = legs.length;
    final start = boardIdx.clamp(0, maxIdx - 1);
    final end = dropIdx.clamp(start + 1, maxIdx);
    final targets = <String>{for (var i = start; i < end; i++) legs[i].id};
    await notifier.applyRideLegSelection(targets);
  }

  Future<void> _pickStop(
    BuildContext context, {
    required List<RideStopModel> stops,
    required List<BillItemModel> legs,
    required SessionRoomNotifier notifier,
    required bool isBoarding,
    required int currentBoard,
    required int currentDrop,
  }) async {
    final maxIdx = legs.length;
    final colors = AppSemanticColors.of(context);
    final theme = Theme.of(context);

    String stopLabel(int idx) {
      if (idx < stops.length && stops[idx].label.trim().isNotEmpty) {
        return stops[idx].label;
      }
      return 'Stop ${idx + 1}';
    }

    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetCtx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                isBoarding
                    ? AppStrings.rideBoardedAtLabel
                    : AppStrings.rideDroppedAtLabel,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.sm),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: maxIdx,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: colors.border),
                  itemBuilder: (_, offset) {
                    final idx = isBoarding ? offset : offset + 1;
                    final isSelected = isBoarding
                        ? idx == currentBoard
                        : idx == currentDrop;
                    return ListTile(
                      minTileHeight: 52,
                      leading: Icon(
                        isBoarding
                            ? Icons.trip_origin_rounded
                            : Icons.location_on_rounded,
                        color: isSelected
                            ? AppColors.oceanBlue
                            : colors.textMuted,
                      ),
                      title: Text(
                        stopLabel(idx),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: isSelected
                              ? FontWeight.w800
                              : FontWeight.w600,
                        ),
                      ),
                      trailing: isSelected
                          ? Icon(
                              Icons.check_circle_rounded,
                              color: colors.successFg,
                            )
                          : null,
                      onTap: () => Navigator.of(sheetCtx).pop(idx),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (picked == null) {
      return;
    }
    var nextBoard = currentBoard;
    var nextDrop = currentDrop;
    if (isBoarding) {
      nextBoard = picked;
      if (nextDrop <= nextBoard) {
        nextDrop = (nextBoard + 1).clamp(1, maxIdx);
      }
    } else {
      nextDrop = picked;
      if (nextBoard >= nextDrop) {
        nextBoard = (nextDrop - 1).clamp(0, maxIdx - 1);
      }
    }
    setState(() {
      _customStopsMode = true;
      _boardIdx = nextBoard;
      _dropIdx = nextDrop;
    });
    await _applyRange(
      notifier: notifier,
      legs: legs,
      boardIdx: nextBoard,
      dropIdx: nextDrop,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionRoomProvider(widget.sessionId));
    final notifier = ref.read(sessionRoomProvider(widget.sessionId).notifier);
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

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
          _openSettlement();
        });
      }
    });

    if (!_hasShownDeletedDialog && state.isDeletedByHost) {
      _scheduleSplitDeletedDialog();
    }

    if (state.isLoading && state.session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        body: const Center(child: SpliqoProgressIndicator()),
      );
    }

    final session = state.session;
    if (session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        appBar: const SpliqoTabHeader(title: AppStrings.rideSplitTitle),
        body: Center(
          child: Text(
            state.errorMessage ?? 'Could not load this ride.',
            style: TextStyle(color: colors.textSecondary),
          ),
        ),
      );
    }

    if (state.isCancelled || state.isRemovedFromSession) {
      final isCancelled = state.isCancelled;
      return Scaffold(
        backgroundColor: colors.canvas,
        appBar: SpliqoTabHeader(
          title: session.title,
          subtitle: isCancelled ? 'Ride Cancelled' : 'Removed from Ride',
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: colors.errorSoftBg,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.errorBorder),
                  ),
                  child: Icon(
                    isCancelled
                        ? Icons.cancel_outlined
                        : Icons.person_remove_outlined,
                    color: colors.errorFg,
                    size: 28,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  isCancelled
                      ? AppStrings.terminalCancelledTitle
                      : AppStrings.terminalRemovedTitle,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  isCancelled
                      ? AppStrings.terminalCancelledSubtitle
                      : AppStrings.terminalRemovedSubtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.textSecondary,
                    height: 1.4,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: AppSpacing.lg),
                FilledButton(
                  onPressed: _goToHome,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(180, 48),
                    backgroundColor: AppColors.brandPrimary,
                    foregroundColor: AppColors.white,
                  ),
                  child: const Text(AppStrings.backToHomeCTA),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final isReviewing = session.status == SessionStatus.reviewing;
    final isLocked = state.isSelectionCompleted || isReviewing;
    final rideDetails = session.rideDetails;
    final legs =
        session.items.where((i) => i.itemKind == BillItemKind.leg).toList()
          ..sort((a, b) => a.position.compareTo(b.position));
    final stops = rideDetails?.stops ?? const <RideStopModel>[];
    final segments = RideSegmentCalculator.deriveRiderSegments(
      orderedLegItems: legs,
      claims: state.claims,
      participants: state.participants,
    );
    final mySeg = state.currentParticipantId != null
        ? segments[state.currentParticipantId!]
        : null;
    final hasHostAssigned = mySeg?.hasHostAssignedClaim ?? false;
    final isFullSelected = !_customStopsMode && (mySeg?.isFullRide ?? false);
    final displayBoard = _customStopsMode
        ? _boardIdx.clamp(0, (legs.length - 1).clamp(0, 14))
        : (mySeg?.boardStopIndex ?? 0);
    final displayDrop = _customStopsMode
        ? _dropIdx.clamp(1, legs.length.clamp(1, 15))
        : (mySeg?.dropStopIndex ?? legs.length.clamp(1, 15));

    String stopName(int idx) {
      if (idx < stops.length && stops[idx].label.trim().isNotEmpty) {
        return stops[idx].label;
      }
      return 'Stop ${idx + 1}';
    }

    final hasOtherCharges =
        (rideDetails?.tollsPaise ?? 0) > 0 ||
        (rideDetails?.otherChargesPaise ?? 0) > 0 ||
        session.taxPaise > 0 ||
        session.discountPaise > 0 ||
        session.roundOffPaise != 0;

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: session.title,
        subtitle: rideDetails != null
            ? '${rideDetails.vehicleType.displayLabel} Split'
            : 'Ride Split',
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ConnectionStatusPill(
              status: state.connectionStatus,
              liveLabel: isReviewing ? 'Reviewing' : 'Assigning',
              isWarningTone: isReviewing,
            ),
            if (session.status == SessionStatus.active && !state.isHost)
              PopupMenuButton<String>(
                icon: const Icon(Icons.more_vert_rounded),
                onSelected: (v) {
                  if (v == 'leave') {
                    unawaited(_confirmLeave(notifier));
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem<String>(
                    value: 'leave',
                    child: Text(AppStrings.leaveSplitAction),
                  ),
                ],
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildDistanceChoiceCard(
                    theme: theme,
                    colors: colors,
                    legs: legs,
                    stops: stops,
                    notifier: notifier,
                    isLocked: isLocked,
                    hasHostAssigned: hasHostAssigned,
                    isFullSelected: isFullSelected,
                    displayBoard: displayBoard,
                    displayDrop: displayDrop,
                    stopName: stopName,
                  ),
                  const SizedBox(height: AppSpacing.md),
                  _buildLegBreakdownCard(
                    theme: theme,
                    colors: colors,
                    state: state,
                    legs: legs,
                    stops: stops,
                    distanceMode: rideDetails?.distanceMode,
                  ),
                  if (hasOtherCharges) ...[
                    const SizedBox(height: AppSpacing.md),
                    _buildChargesSummaryCard(
                      theme: theme,
                      colors: colors,
                      session: session,
                      state: state,
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  _buildFellowRidersCard(theme, colors, state),
                ],
              ),
            ),
          ),
          _buildFooter(
            theme: theme,
            colors: colors,
            state: state,
            notifier: notifier,
            isLocked: isLocked,
            isReviewing: isReviewing,
          ),
        ],
      ),
    );
  }

  Widget _buildDistanceChoiceCard({
    required ThemeData theme,
    required AppSemanticColors colors,
    required List<BillItemModel> legs,
    required List<RideStopModel> stops,
    required SessionRoomNotifier notifier,
    required bool isLocked,
    required bool hasHostAssigned,
    required bool isFullSelected,
    required int displayBoard,
    required int displayDrop,
    required String Function(int) stopName,
  }) {
    final canPickStops = legs.length >= 2;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.trip_origin_rounded, color: colors.infoFg, size: 18),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  'Your Ride Distance',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              if (hasHostAssigned)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: colors.infoSoftBg,
                    borderRadius: AppRadius.roundedFull,
                  ),
                  child: Text(
                    'Assigned by Host',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.infoFg,
                      fontWeight: FontWeight.w800,
                      fontSize: 10,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Row(
            children: [
              Expanded(
                child: _ChoicePillButton(
                  key: const ValueKey('ride_participant_full_btn'),
                  label: AppStrings.rideFullRideLabel,
                  icon: Icons.route_rounded,
                  selected: isFullSelected,
                  enabled: !isLocked && legs.isNotEmpty,
                  colors: colors,
                  onTap: () {
                    unawaited(HapticFeedbackService.selection());
                    setState(() => _customStopsMode = false);
                    unawaited(
                      _applyRange(
                        notifier: notifier,
                        legs: legs,
                        boardIdx: 0,
                        dropIdx: legs.length,
                      ),
                    );
                  },
                ),
              ),
              if (canPickStops) ...[
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: _ChoicePillButton(
                    key: const ValueKey('ride_participant_stops_btn'),
                    label: AppStrings.rideSelectStopsLabel,
                    icon: Icons.edit_location_alt_outlined,
                    selected: !isFullSelected,
                    enabled: !isLocked,
                    colors: colors,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      setState(() {
                        _customStopsMode = true;
                        _boardIdx = displayBoard;
                        _dropIdx = displayDrop;
                      });
                    },
                  ),
                ),
              ],
            ],
          ),
          if (canPickStops && !isFullSelected) ...[
            const SizedBox(height: AppSpacing.sm + 4),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isLocked
                        ? null
                        : () => _pickStop(
                            context,
                            stops: stops,
                            legs: legs,
                            notifier: notifier,
                            isBoarding: true,
                            currentBoard: displayBoard,
                            currentDrop: displayDrop,
                          ),
                    icon: const Icon(Icons.trip_origin_rounded, size: 16),
                    label: Text(
                      stopName(displayBoard),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(Icons.arrow_forward_rounded, size: 16),
                ),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isLocked
                        ? null
                        : () => _pickStop(
                            context,
                            stops: stops,
                            legs: legs,
                            notifier: notifier,
                            isBoarding: false,
                            currentBoard: displayBoard,
                            currentDrop: displayDrop,
                          ),
                    icon: const Icon(Icons.location_on_rounded, size: 16),
                    label: Text(
                      stopName(displayDrop),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
          ],
          if (isLocked) ...[
            const SizedBox(height: AppSpacing.xs + 2),
            Text(
              AppStrings.selectionLockedNotice,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLegBreakdownCard({
    required ThemeData theme,
    required AppSemanticColors colors,
    required SessionRoomState state,
    required List<BillItemModel> legs,
    required List<RideStopModel> stops,
    required RideDistanceMode? distanceMode,
  }) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.route_rounded, color: colors.primaryFg, size: 18),
              const SizedBox(width: AppSpacing.sm),
              Text(
                'Route Segments',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          for (var i = 0; i < legs.length; i++) ...[
            if (i > 0) Divider(height: AppSpacing.md, color: colors.border),
            _LegRow(
              leg: legs[i],
              distanceMeters: i + 1 < stops.length
                  ? stops[i + 1].distanceFromPrevMeters
                  : null,
              isEqualMode: distanceMode == RideDistanceMode.equalLegs,
              claimants: state.getClaimantsForItem(legs[i].id),
              mySharePaise: state.mySharePaiseForItem(legs[i]),
              isClaimedByMe: state.isItemClaimedByMe(legs[i].id),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildChargesSummaryCard({
    required ThemeData theme,
    required AppSemanticColors colors,
    required SessionModel session,
    required SessionRoomState state,
  }) {
    final rd = session.rideDetails;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Extra Charges & Adjustments',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          if ((rd?.tollsPaise ?? 0) > 0)
            _SummaryRow(
              label: AppStrings.rideTollsLabel,
              paise: rd!.tollsPaise,
            ),
          if ((rd?.otherChargesPaise ?? 0) > 0)
            _SummaryRow(
              label: AppStrings.rideOtherChargesLabel,
              paise: rd!.otherChargesPaise,
            ),
          if (session.taxPaise > 0)
            _SummaryRow(
              label: AppStrings.rideTaxLabel,
              paise: session.taxPaise,
            ),
          if (session.discountPaise > 0)
            _SummaryRow(
              label: 'Discount',
              paise: -session.discountPaise,
              isDiscount: true,
            ),
          Divider(height: AppSpacing.md, color: colors.border),
          _SummaryRow(
            label: 'Your other charges (Estimated)',
            paise: state.myAdjustmentEstimatePaise,
            emphasize: true,
          ),
        ],
      ),
    );
  }

  Widget _buildFellowRidersCard(
    ThemeData theme,
    AppSemanticColors colors,
    SessionRoomState state,
  ) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '${AppStrings.rideRidersTitle} (${state.participants.length})',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final p in state.participants)
                Chip(
                  avatar: ParticipantAvatar(
                    seed: p.avatarSeed,
                    displayName: p.displayName,
                    isHost: p.role == ParticipantRole.host,
                    radius: 12,
                  ),
                  label: Text(
                    p.isSelectionCompleted
                        ? '${p.displayName} · Done'
                        : p.displayName,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFooter({
    required ThemeData theme,
    required AppSemanticColors colors,
    required SessionRoomState state,
    required SessionRoomNotifier notifier,
    required bool isLocked,
    required bool isReviewing,
  }) {
    final legsPaise = state.myItemsSubtotalPaise;
    final adjPaise = state.myAdjustmentEstimatePaise;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.md),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              AppStrings.estimatedTag,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.warningFg,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Subject to change as others finish',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Ride ${CurrencyFormatter.formatPaise(legsPaise)}'
                          '${adjPaise != 0 ? ' + charges ${CurrencyFormatter.formatPaise(adjPaise)}' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedPaiseCounter(
                    amountPaise: state.estimatedSharePaise,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm + 4),
              FilledButton.icon(
                onPressed: isLocked || state.isMutatingRoom
                    ? null
                    : () async {
                        unawaited(HapticFeedbackService.impact());
                        await notifier.completeSelection();
                      },
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                  backgroundColor: AppColors.brandPrimary,
                  foregroundColor: AppColors.white,
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.roundedFull,
                  ),
                ),
                icon: Icon(
                  isLocked ? Icons.lock_rounded : Icons.check_circle_rounded,
                  size: 18,
                ),
                label: Text(
                  isReviewing
                      ? 'Waiting for host to finalise'
                      : (state.isSelectionCompleted
                            ? AppStrings.selectionCompleted
                            : AppStrings.doneSelectingCTA),
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChoicePillButton extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.colors,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final bg = selected ? AppColors.oceanBlue : colors.infoSoftBg;
    final fg = selected ? AppColors.white : colors.infoFg;
    return Material(
      color: bg,
      borderRadius: AppRadius.roundedMd,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: AppRadius.roundedMd,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedMd,
            border: Border.all(
              color: selected ? AppColors.oceanBlue : colors.infoBorder,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: fg),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(color: fg, fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LegRow extends StatelessWidget {
  const new({
    required this.leg,
    required this.distanceMeters,
    required this.isEqualMode,
    required this.claimants,
    required this.mySharePaise,
    required this.isClaimedByMe,
  });

  final BillItemModel leg;
  final int? distanceMeters;
  final bool isEqualMode;
  final List<ParticipantModel> claimants;
  final int? mySharePaise;
  final bool isClaimedByMe;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final distText = isEqualMode
        ? 'Equal leg'
        : (distanceMeters != null
              ? DistanceParser.formatMeters(distanceMeters!)
              : null);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                leg.name,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                [
                  if (distText != null) distText,
                  '${claimants.length} ${claimants.length == 1 ? 'rider' : 'riders'}',
                ].join(' · '),
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ],
          ),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              CurrencyFormatter.formatPaise(leg.pricePaise),
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: colors.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            if (isClaimedByMe && mySharePaise != null)
              Text(
                'You: ${CurrencyFormatter.formatPaise(mySharePaise!)}',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.successFg,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _SummaryRow extends StatelessWidget {
  const new({
    required this.label,
    required this.paise,
    this.isDiscount = false,
    this.emphasize = false,
  });

  final String label;
  final int paise;
  final bool isDiscount;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final prefix = isDiscount ? '' : (paise >= 0 ? '' : '');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: emphasize ? colors.textPrimary : colors.textSecondary,
                fontWeight: emphasize ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
          Text(
            '$prefix${CurrencyFormatter.formatPaise(paise)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: isDiscount
                  ? colors.successFg
                  : (emphasize ? colors.infoFg : colors.textPrimary),
              fontWeight: emphasize ? FontWeight.w800 : FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}
