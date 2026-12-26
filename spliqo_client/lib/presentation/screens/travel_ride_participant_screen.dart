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
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/travel/ride_segment_calculator.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/cancelled_session_scaffold.dart';
import 'package:spliqo/presentation/widgets/connection_status_pill.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/travel/ride_stop_picker_sheet.dart';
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
  bool _hasRedirectedForFlow = false;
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

  Future<void> _confirmLockSelection(SessionRoomNotifier notifier) async {
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: 'Lock Selection?',
        icon: Icons.lock_outline_rounded,
        iconColor: colors.primaryFg,
        iconBgColor: colors.primarySoftBg,
        iconBorderColor: colors.primaryBorder,
        content: Text(
          'Your selections will be locked and you won’t be able to change your route unless the host updates it.',
          style: TextStyle(color: colors.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.brandPrimary,
              foregroundColor: AppColors.white,
            ),
            child: const Text('Confirm & Lock'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    unawaited(HapticFeedbackService.impact());
    await notifier.completeSelection();
  }

  Future<void> _applyRange({
    required SessionRoomNotifier notifier,
    required List<BillItemModel> legs,
    required int boardIdx,
    required int dropIdx,
  }) async {
    if (legs.isEmpty) {
      return;
    }
    final maxIdx = legs.length;
    final start = boardIdx.clamp(0, maxIdx - 1);
    final end = dropIdx.clamp(start + 1, maxIdx);
    final targets = <String>{for (var i = start; i < end; i++) legs[i].id};
    final prevError = ref
        .read(sessionRoomProvider(widget.sessionId))
        .errorMessage;
    await notifier.applyRideLegSelection(targets);
    if (!mounted) {
      return;
    }
    final nextState = ref.read(sessionRoomProvider(widget.sessionId));
    if (nextState.errorMessage != null && nextState.errorMessage != prevError) {
      setState(() => _customStopsMode = false);
      SpliqoToast.error(context, nextState.errorMessage!);
    }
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

    String stopLabel(int idx) {
      if (idx < stops.length && stops[idx].label.trim().isNotEmpty) {
        return stops[idx].label;
      }
      return 'Stop ${idx + 1}';
    }

    final picked = await showRideStopPickerSheet(
      context,
      isBoarding: isBoarding,
      stopLabels: [for (var i = 0; i <= maxIdx; i++) stopLabel(i)],
      selectedIndex: isBoarding ? currentBoard : currentDrop,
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

    final currentSession = state.session;
    if (!_hasRedirectedForFlow &&
        currentSession != null &&
        currentSession.status != SessionStatus.finalized &&
        (currentSession.category != SessionCategory.travelRide ||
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
        _openSettlement();
      });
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
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  state.errorMessage ?? 'Could not load this ride.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.textSecondary),
                ),
                const SizedBox(height: AppSpacing.md),
                FilledButton(
                  onPressed: _goToHome,
                  style: FilledButton.styleFrom(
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

    if (state.isCancelled && !state.isRemovedFromSession) {
      return CancelledSessionScaffold(state: state, onBackHome: _goToHome);
    }

    if (state.isRemovedFromSession) {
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
    final useCustomStops = _customStopsMode && !hasHostAssigned;
    final isSelectionLocked = isLocked || hasHostAssigned;
    final isFullSelected = !useCustomStops && (mySeg?.isFullRide ?? false);
    final displayBoard = useCustomStops
        ? _boardIdx.clamp(0, (legs.length - 1).clamp(0, 14))
        : (mySeg?.boardStopIndex ?? 0);
    final displayDrop = useCustomStops
        ? _dropIdx.clamp(1, legs.length.clamp(1, 15))
        : (mySeg?.dropStopIndex ?? legs.length.clamp(1, 15));

    String stopName(int idx) {
      if (idx < stops.length && stops[idx].label.trim().isNotEmpty) {
        return stops[idx].label;
      }
      return 'Stop ${idx + 1}';
    }

    final hasAnyCharge =
        (rideDetails?.baseFarePaise ?? 0) > 0 ||
        (rideDetails?.fuelPaise ?? 0) > 0 ||
        (rideDetails?.tollsPaise ?? 0) > 0 ||
        (rideDetails?.otherChargesPaise ?? 0) > 0 ||
        session.serviceChargePaise > 0 ||
        session.taxPaise > 0 ||
        session.discountPaise > 0 ||
        session.roundOffPaise != 0 ||
        session.totalPaise > 0;
    final hasMyClaim = legs.any((l) => state.isItemClaimedByMe(l.id));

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
            if (isReviewing)
              ConnectionStatusPill(
                status: state.connectionStatus,
                liveLabel: 'Reviewing',
                isWarningTone: true,
              )
            else if (state.connectionStatus != RealtimeConnectionStatus.live)
              ConnectionStatusPill(status: state.connectionStatus),
            if (session.status == SessionStatus.active && !state.isHost)
              TextButton.icon(
                key: const ValueKey('ride_participant_leave_btn'),
                onPressed: state.isMutatingRoom
                    ? null
                    : () => unawaited(_confirmLeave(notifier)),
                style: TextButton.styleFrom(
                  foregroundColor: colors.errorFg,
                  minimumSize: const Size(48, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                icon: const Icon(Icons.logout_rounded, size: 18),
                label: const Text(
                  'Leave',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: notifier.refresh,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(AppLayout.pageHorizontalPadding),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppLayout.maxContentWidth,
                    ),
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
                          isSelectionLocked: isSelectionLocked,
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
                        if (hasAnyCharge) ...[
                          const SizedBox(height: AppSpacing.md),
                          _buildChargesSummaryCard(
                            theme: theme,
                            colors: colors,
                            session: session,
                            state: state,
                            hasMyClaim: hasMyClaim,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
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
    required bool isSelectionLocked,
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
                  enabled: !isSelectionLocked && legs.isNotEmpty,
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
                    enabled: !isSelectionLocked,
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
                    onPressed: isSelectionLocked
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
                    label: Text(stopName(displayBoard)),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: Icon(Icons.arrow_forward_rounded, size: 16),
                ),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: isSelectionLocked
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
                    label: Text(stopName(displayDrop)),
                  ),
                ),
              ],
            ),
          ],
          if (isSelectionLocked) ...[
            const SizedBox(height: AppSpacing.sm + 4),
            Row(
              children: [
                Icon(
                  Icons.lock_outline_rounded,
                  size: 14,
                  color: hasHostAssigned ? colors.infoFg : colors.textSecondary,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    isLocked
                        ? 'Your selections are locked. If changes needed, ask host.'
                        : 'Your route was assigned by the host and cannot be edited.',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: hasHostAssigned
                          ? colors.infoFg
                          : colors.textSecondary,
                    ),
                  ),
                ),
              ],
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
    required bool hasMyClaim,
  }) {
    final rd = session.rideDetails;
    final isSelfDrive = rd?.vehicleType == RideVehicleType.selfDrive;
    final baseFarePaise = rd?.baseFarePaise ?? 0;
    final fuelPaise = rd?.fuelPaise ?? 0;
    final tollsPaise = rd?.tollsPaise ?? 0;
    final otherChargesPaise = rd?.otherChargesPaise ?? 0;
    final hasPrimaryPool = baseFarePaise + fuelPaise > 0;
    final showFallbackServiceCharge =
        rd == null && session.serviceChargePaise > 0;
    final hasAdjustments =
        (hasPrimaryPool && (tollsPaise > 0 || otherChargesPaise > 0)) ||
        showFallbackServiceCharge ||
        session.taxPaise > 0 ||
        session.discountPaise > 0 ||
        session.roundOffPaise != 0;
    final myAdjPaise = state.myAdjustmentEstimatePaise;

    final rows = <Widget>[
      if (baseFarePaise > 0)
        _ChargeBreakdownRow(
          label: isSelfDrive
              ? AppStrings.rideRentalLabel
              : AppStrings.rideBaseFareLabel,
          subtitle: 'Ride total (split by distance)',
          valueText: CurrencyFormatter.formatPaise(baseFarePaise),
          valueColor: colors.textSecondary,
        ),
      if (fuelPaise > 0)
        _ChargeBreakdownRow(
          label: AppStrings.rideFuelLabel,
          subtitle: 'Ride total (split by distance)',
          valueText: CurrencyFormatter.formatPaise(fuelPaise),
          valueColor: colors.textSecondary,
        ),
      if (tollsPaise > 0)
        _ChargeBreakdownRow(
          label: AppStrings.rideTollsLabel,
          subtitle: hasPrimaryPool
              ? 'Ride total (split proportionally)'
              : 'Ride total (split by distance)',
          valueText: CurrencyFormatter.formatPaise(tollsPaise),
          valueColor: colors.textSecondary,
        ),
      if (otherChargesPaise > 0)
        _ChargeBreakdownRow(
          label: AppStrings.rideOtherChargesLabel,
          subtitle: hasPrimaryPool
              ? 'Ride total (split proportionally)'
              : 'Ride total (split by distance)',
          valueText: CurrencyFormatter.formatPaise(otherChargesPaise),
          valueColor: colors.textSecondary,
        ),
      if (showFallbackServiceCharge)
        _ChargeBreakdownRow(
          label: 'Tolls & Other Charges',
          subtitle: 'Ride total (split proportionally)',
          valueText: CurrencyFormatter.formatPaise(session.serviceChargePaise),
          valueColor: colors.textSecondary,
        ),
      if (session.taxPaise > 0)
        _ChargeBreakdownRow(
          label: AppStrings.rideTaxLabel,
          subtitle: 'Ride total (split proportionally)',
          valueText: CurrencyFormatter.formatPaise(session.taxPaise),
          valueColor: colors.textSecondary,
        ),
      if (session.discountPaise > 0)
        _ChargeBreakdownRow(
          label: 'Discount',
          subtitle: 'Ride total (applied proportionally)',
          valueText: '−${CurrencyFormatter.formatPaise(session.discountPaise)}',
          valueColor: colors.successFg,
        ),
      if (session.roundOffPaise != 0)
        _ChargeBreakdownRow(
          label: 'Round off',
          subtitle: 'Ride total',
          valueText: _formatSignedPaise(session.roundOffPaise),
          valueColor: colors.textSecondary,
        ),
    ];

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
              Icon(
                isSelfDrive
                    ? Icons.local_gas_station_rounded
                    : Icons.payments_outlined,
                color: colors.tealFg,
                size: 18,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  AppStrings.rideChargesTitle,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) const SizedBox(height: AppSpacing.sm),
            rows[i],
          ],
          if (rows.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm + 2),
            Divider(height: 1, color: colors.border),
            const SizedBox(height: AppSpacing.sm + 2),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  'Ride Total',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                CurrencyFormatter.formatPaise(session.totalPaise),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w900,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          if (hasAdjustments && hasMyClaim) ...[
            const SizedBox(height: AppSpacing.xs + 4),
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Your other charges (${AppStrings.estimatedTag})',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                Text(
                  _formatSignedPaise(myAdjPaise),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: myAdjPaise < 0 ? colors.successFg : colors.infoFg,
                    fontWeight: FontWeight.w800,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  String _formatSignedPaise(int paise) {
    if (paise == 0) {
      return CurrencyFormatter.formatPaise(0);
    }
    final sign = paise < 0 ? '−' : '+';
    return '$sign${CurrencyFormatter.formatPaise(paise.abs())}';
  }

  Widget _buildFooter({
    required ThemeData theme,
    required AppSemanticColors colors,
    required SessionRoomState state,
    required SessionRoomNotifier notifier,
    required bool isLocked,
    required bool isReviewing,
  }) {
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
                    child: Text(
                      AppStrings.estimatedTag,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.warningFg,
                        fontWeight: FontWeight.w800,
                      ),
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
                key: const ValueKey('ride_participant_done_btn'),
                onPressed: isLocked || state.isMutatingRoom
                    ? null
                    : () => unawaited(_confirmLockSelection(notifier)),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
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
        ),
        if (claimants.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.xs + 2),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in claimants)
                Container(
                  padding: const EdgeInsets.fromLTRB(4, 3, 8, 3),
                  decoration: BoxDecoration(
                    color: colors.surfaceVariant,
                    borderRadius: AppRadius.roundedFull,
                    border: Border.all(color: colors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ParticipantAvatar(
                        seed: p.avatarSeed,
                        displayName: p.displayName,
                        isHost: p.role == ParticipantRole.host,
                        radius: 10,
                      ),
                      const SizedBox(width: 5),
                      Flexible(
                        child: Text(
                          p.displayName,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w600,
                            fontSize: 11,
                          ),
                        ),
                      ),
                      if (p.isSelectionCompleted) ...[
                        const SizedBox(width: 3),
                        Icon(
                          Icons.check_circle_rounded,
                          size: 12,
                          color: colors.successFg,
                        ),
                      ],
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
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
