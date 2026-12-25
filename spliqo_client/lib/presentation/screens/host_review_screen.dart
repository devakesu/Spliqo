import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_navigation.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/screens/settlement_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/participant_items_sheet.dart';
import 'package:spliqo/presentation/widgets/resolve_unclaimed_sheet.dart';
import 'package:spliqo/presentation/widgets/select_payout_method_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/session_providers.dart';

/// Screen 3: Host Review & Finalisation Screen (STANDARDS.md §3.5 & §4.4).
///
/// Uses the shared [SpliqoTabHeader], separates Allocated / Unallocated /
/// Adjustments totals, previews per-participant estimated shares (pure integer
/// paise), and anchors the authoritative finalisation CTA inside a sticky dock.
class HostReviewScreen extends ConsumerStatefulWidget {
  const new({required this.sessionId, super.key});

  final String sessionId;

  @override
  ConsumerState<HostReviewScreen> createState() => _HostReviewScreenState();
}

class _HostReviewScreenState extends ConsumerState<HostReviewScreen> {
  bool _isReopening = false;
  bool _hasNavigatedToSettlement = false;
  String? _errorMessage;

  Future<void> _confirmReopenRoom() async {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final sessionCat = ref
        .read(sessionRoomProvider(widget.sessionId))
        .session
        ?.category;
    final isTravel = sessionCat?.isTravel ?? false;
    final isRide = sessionCat?.isRide ?? false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedXl,
          side: BorderSide(color: colors.border),
        ),
        titlePadding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.sm,
        ),
        contentPadding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.infoSoftBg,
                borderRadius: AppRadius.roundedSm,
                border: Border.all(color: colors.infoBorder),
              ),
              child: Icon(
                Icons.lock_open_rounded,
                color: colors.infoFg,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpacing.sm + 4),
            Expanded(
              child: Text(
                'Reopen Room?',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          isRide
              ? 'Reopening the ride moves the session back to active selection and allows riders to modify their route selections (STANDARDS.md §3.3).'
              : (isTravel
                    ? 'Reopening the trip moves the session back to active selection and allows travellers to modify their ticket assignments (STANDARDS.md §3.3).'
                    : 'Reopening the room moves the session back to active selection and allows participants to modify their item claims (STANDARDS.md §3.3).'),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: colors.textPrimary,
                    side: BorderSide(color: colors.borderStrong),
                  ),
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    backgroundColor: colors.infoFg,
                    foregroundColor: AppColors.white,
                  ),
                  icon: const Icon(Icons.lock_open_rounded, size: 18),
                  label: const Text('Reopen Room'),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      setState(() {
        _isReopening = true;
        _errorMessage = null;
      });
      try {
        final repo = ref.read(sessionRepositoryProvider);
        await repo.reopenRoom(widget.sessionId);
        await ref
            .read(sessionRoomProvider(widget.sessionId).notifier)
            .refresh();
        ref.invalidate(activeSessionsProvider);
        if (mounted) {
          final refreshed = ref
              .read(sessionRoomProvider(widget.sessionId))
              .session;
          if (refreshed?.category == SessionCategory.travelRide) {
            final args = TravelRideRouteArgs(initialSession: refreshed);
            replaceSessionRoute(
              context,
              goRoutePath: AppRoutes.travelRide,
              extra: args,
              fallbackBuilder: (_) => TravelRideScreen(args: args),
            );
          } else if (refreshed?.category == SessionCategory.travelTransit) {
            final args = TravelTransitRouteArgs(
              mode: TravelEntryMode.manual,
              initialSession: refreshed,
            );
            replaceSessionRoute(
              context,
              goRoutePath: AppRoutes.travelTransit,
              extra: args,
              fallbackBuilder: (_) => TravelTransitScreen(args: args),
            );
          } else {
            replaceSessionRoute(
              context,
              goRoutePath: AppRoutes.room(widget.sessionId),
              fallbackBuilder: (_) =>
                  ActiveRoomScreen(sessionId: widget.sessionId),
            );
          }
        }
      } on Object catch (e) {
        if (mounted) {
          setState(() {
            _isReopening = false;
            _errorMessage = 'Could not reopen room: $e';
          });
        }
      }
    }
  }

  Future<void> _openResolveModal(
    List<BillItemModel> unclaimedItems,
    List<ParticipantModel> participants,
    String? currentParticipantId, {
    required bool isTravel,
    bool isRide = false,
  }) async {
    String? resolutionMessage;
    final result = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return ResolveUnclaimedSheet(
          unclaimedItems: unclaimedItems,
          participants: participants,
          currentParticipantId: currentParticipantId,
          isTravel: isTravel,
          isRide: isRide,
          onResolve: ({required action, targetParticipantId, itemIds}) async {
            final repo = ref.read(sessionRepositoryProvider);
            await repo.resolveUnclaimed(
              sessionId: widget.sessionId,
              action: action,
              targetParticipantId: targetParticipantId,
              itemIds: itemIds,
            );
            // Refresh INSIDE the modal's loading state so the Review page is
            // already updated on the very first frame after the sheet closes.
            await ref
                .read(sessionRoomProvider(widget.sessionId).notifier)
                .refresh();

            final count = itemIds?.length ?? unclaimedItems.length;
            final unit = isRide
                ? (count == 1 ? 'route' : 'routes')
                : (isTravel
                      ? (count == 1 ? 'ticket' : 'tickets')
                      : (count == 1 ? 'item' : 'items'));
            final peopleLabel = isRide
                ? 'riders'
                : (isTravel ? 'travellers' : 'participants');
            resolutionMessage = switch (action) {
              'split_all' =>
                'Split $count $unit equally among all $peopleLabel.',
              'host_absorb' => 'Assigned $count $unit to host.',
              'assign_to_participant' => () {
                final target = participants
                    .cast<ParticipantModel?>()
                    .firstWhere(
                      (p) => p?.id == targetParticipantId,
                      orElse: () => null,
                    );
                return target != null
                    ? 'Assigned $count $unit to ${target.displayName}.'
                    : 'Assigned $count $unit.';
              }(),
              _ => 'Updated $count $unit.',
            };
          },
        );
      },
    );

    if (result == true && mounted && resolutionMessage != null) {
      SpliqoToast.success(context, resolutionMessage!);
    }
  }

  Future<void> _finalizeBill() async {
    setState(() => _errorMessage = null);
    final finalized = await SelectPayoutMethodSheet.show(
      context,
      onConfirm: ({required type, required value}) async {
        final repo = ref.read(sessionRepositoryProvider);
        await repo.finalizeSession(
          widget.sessionId,
          payoutMethodType: type,
          payoutMethodValue: value,
        );
        ref
          ..invalidate(payoutProfileProvider)
          ..invalidate(activeSessionsProvider)
          ..invalidate(hostDraftSessionsProvider);
      },
    );

    if (finalized == true && mounted && !_hasNavigatedToSettlement) {
      _hasNavigatedToSettlement = true;
      replaceSessionRoute(
        context,
        goRoutePath: AppRoutes.settle(widget.sessionId),
        fallbackBuilder: (_) => SettlementScreen(sessionId: widget.sessionId),
      );
    }
  }

  /// MONEY: Computes each participant's pre-finalisation item subtotal using
  /// pure integer `splitExact` (Largest Remainder parity with Backend).
  Map<String, int> _computeParticipantItemsPaise(
    SessionModel session,
    List<ClaimModel> claims,
    List<ParticipantModel> participants,
  ) {
    final totals = <String, int>{for (final p in participants) p.id: 0};
    for (final item in session.items) {
      final claimantIds = claims
          .where((c) => c.itemId == item.id)
          .map((c) => c.participantId)
          .toSet();
      if (claimantIds.isEmpty) {
        continue;
      }
      final shares = splitExact(item.pricePaise, {
        for (final id in claimantIds) id: 1,
      });
      for (final entry in shares.entries) {
        totals[entry.key] = (totals[entry.key] ?? 0) + entry.value;
      }
    }
    return totals;
  }

  Future<void> _openParticipantItemsSheet({
    required ParticipantModel participant,
    required bool isYou,
    required SessionModel session,
    required List<ClaimModel> claims,
    required int estimatedSharePaise,
  }) {
    return ParticipantItemsSheet.show(
      context,
      participant: participant,
      isYou: isYou,
      session: session,
      claims: claims,
      isFinalized: false,
      summaryTotalPaise: estimatedSharePaise,
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionRoomProvider(widget.sessionId));
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (state.isLoading && state.session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        body: const SpliqoLoadingState(label: 'Loading bill review…'),
      );
    }

    final session = state.session;
    if (session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        appBar: const SpliqoTabHeader(
          title: 'Final Review',
          subtitle: 'Session unavailable',
        ),
        body: Center(
          child: Text(
            state.errorMessage ?? 'Session not found.',
            style: TextStyle(color: colors.textSecondary),
          ),
        ),
      );
    }

    final isTravel = session.category.isTravel;
    final isRide = session.category.isRide;

    // Partition claimed vs unclaimed items (integer paise only).
    final claimedItemIds = state.claims.map((c) => c.itemId).toSet();
    final unclaimedItems = session.items
        .where((i) => !claimedItemIds.contains(i.id))
        .toList();
    final hasUnclaimed = unclaimedItems.isNotEmpty;
    final unclaimedSubtotalPaise = unclaimedItems.fold<int>(
      0,
      (sum, i) => sum + i.pricePaise,
    );
    final allocatedSubtotalPaise =
        session.subtotalPaise - unclaimedSubtotalPaise;
    final adjustmentsPaise = session.totalPaise - session.subtotalPaise;
    final countableItems = isTravel
        ? session.items.where((i) => !i.isSharedFee).toList()
        : session.items;
    final countableUnclaimed = countableItems
        .where((i) => !claimedItemIds.contains(i.id))
        .length;
    final itemCount = countableItems.length;
    final claimedCount = itemCount - countableUnclaimed;
    final progress = itemCount > 0 ? claimedCount / itemCount : 0.0;

    final itemsPaiseByParticipant = _computeParticipantItemsPaise(
      session,
      state.claims,
      state.participants,
    );

    final reopenAction = FilledButton.tonalIcon(
      onPressed: _isReopening ? null : _confirmReopenRoom,
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 40),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm + 4),
        backgroundColor: colors.infoSoftBg,
        foregroundColor: colors.infoFg,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(color: colors.infoBorder),
        ),
      ),
      icon: const Icon(Icons.lock_open_rounded, size: 17),
      label: const Text(
        'Reopen',
        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      ),
    );

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: 'Final Review',
        subtitle: session.title,
        trailing: reopenAction,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.md,
                AppSpacing.lg,
              ),
              children: [
                // 1. Session Summary Hero Card (overflow-safe)
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: AppRadius.roundedLg,
                    border: Border.all(
                      color: hasUnclaimed
                          ? colors.warningBorder
                          : colors.primaryBorder,
                    ),
                    boxShadow: isDark ? null : AppShadows.softCard,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: hasUnclaimed
                                  ? colors.warningSoftBg
                                  : colors.successSoftBg,
                              borderRadius: AppRadius.roundedMd,
                              border: Border.all(
                                color: hasUnclaimed
                                    ? colors.warningBorder
                                    : colors.successBorder,
                              ),
                            ),
                            child: Icon(
                              hasUnclaimed
                                  ? Icons.pending_actions_rounded
                                  : Icons.verified_rounded,
                              size: 22,
                              color: hasUnclaimed
                                  ? colors.warningFg
                                  : colors.successFg,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm + 4),
                          Expanded(
                            child: Text(
                              session.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                                letterSpacing: -0.2,
                              ),
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm + 2,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: hasUnclaimed
                                      ? colors.warningBadgeBg
                                      : colors.successBadgeBg,
                                  borderRadius: AppRadius.roundedFull,
                                  border: Border.all(
                                    color: hasUnclaimed
                                        ? colors.warningBorder
                                        : colors.successBorder,
                                  ),
                                ),
                                child: Text(
                                  session.status.name.toUpperCase(),
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    color: hasUnclaimed
                                        ? colors.warningFg
                                        : colors.successFg,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                isRide
                                    ? 'Total Ride ${CurrencyFormatter.formatPaise(session.totalPaise)}'
                                    : (isTravel
                                          ? 'Total Trip ${CurrencyFormatter.formatPaise(session.totalPaise)}'
                                          : 'Total Bill ${CurrencyFormatter.formatPaise(session.totalPaise)}'),
                                textAlign: TextAlign.end,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: colors.textPrimary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: AppSpacing.md),
                      // Allocation progress bar
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              isRide
                                  ? '$claimedCount/$itemCount ${itemCount == 1 ? "route" : "routes"} covered'
                                  : (isTravel
                                        ? '$claimedCount/$itemCount tickets assigned'
                                        : '$claimedCount/$itemCount items allocated'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: hasUnclaimed
                                    ? colors.textSecondary
                                    : colors.successFg,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          Text(
                            '${(progress * 100).round()}%',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: hasUnclaimed
                                  ? colors.warningFg
                                  : colors.successFg,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      SpliqoLinearProgress(
                        value: progress,
                        height: 7,
                        color: hasUnclaimed
                            ? colors.warningFg
                            : colors.successFg,
                      ),
                      const SizedBox(height: AppSpacing.sm + 4),
                      // Separated Allocated / Unallocated / Adjustments metrics (STANDARDS.md §15.3.4)
                      Row(
                        children: [
                          Expanded(
                            child: _MetricTile(
                              label: 'Allocated',
                              amountPaise: allocatedSubtotalPaise,
                              bgColor: colors.successSoftBg,
                              fgColor: colors.successFg,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs + 2),
                          Expanded(
                            child: _MetricTile(
                              label: 'Unallocated',
                              amountPaise: unclaimedSubtotalPaise,
                              bgColor: hasUnclaimed
                                  ? colors.warningSoftBg
                                  : colors.surfaceVariant,
                              fgColor: hasUnclaimed
                                  ? colors.warningFg
                                  : colors.textMuted,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs + 2),
                          Expanded(
                            child: _MetricTile(
                              label: 'Tax & Adj.',
                              amountPaise: adjustmentsPaise,
                              bgColor: colors.infoSoftBg,
                              fgColor: colors.infoFg,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: AppSpacing.md),

                // 2. Unclaimed Items Banner (colored action button with icon)
                if (hasUnclaimed) ...[
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.warningSoftBg,
                      borderRadius: AppRadius.roundedLg,
                      border: Border.all(color: colors.warningBorder),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: colors.surface,
                                borderRadius: AppRadius.roundedSm,
                                border: Border.all(color: colors.warningBorder),
                              ),
                              child: Icon(
                                Icons.warning_amber_rounded,
                                color: colors.warningFg,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.sm + 2),
                            Expanded(
                              child: Text(
                                isRide
                                    ? 'Unassigned Routes (${unclaimedItems.length})'
                                    : (isTravel
                                          ? 'Unassigned Tickets (${unclaimedItems.length})'
                                          : 'Unresolved Items (${unclaimedItems.length})'),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: colors.warningFg,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs + 2),
                        Text(
                          isRide
                              ? 'You cannot finalise the ride until all routes are assigned. Choose how to distribute ${CurrencyFormatter.formatPaise(unclaimedSubtotalPaise)}.'
                              : (isTravel
                                    ? 'You cannot finalise the trip until all tickets are assigned. Choose how to distribute ${CurrencyFormatter.formatPaise(unclaimedSubtotalPaise)}.'
                                    : 'You cannot finalise the bill until all items are allocated. Choose how to distribute ${CurrencyFormatter.formatPaise(unclaimedSubtotalPaise)}.'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textPrimary,
                            height: 1.4,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm + 4),
                        ElevatedButton.icon(
                          onPressed: () => _openResolveModal(
                            unclaimedItems,
                            state.participants,
                            state.currentParticipantId,
                            isTravel: isTravel,
                            isRide: isRide,
                          ),
                          icon: const Icon(
                            Icons.auto_fix_high_rounded,
                            size: 19,
                          ),
                          label: Text(
                            isRide
                                ? 'Resolve Unassigned Routes'
                                : (isTravel
                                      ? 'Resolve Unassigned Tickets'
                                      : 'Resolve Unclaimed Items'),
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            backgroundColor: AppColors.terracotta,
                            foregroundColor: AppColors.white,
                            shape: const RoundedRectangleBorder(
                              borderRadius: AppRadius.roundedMd,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                ],

                // 3. Participant Allocation Preview
                _SectionHeader(
                  icon: Icons.groups_rounded,
                  title: isRide
                      ? 'Rider Allocation Preview'
                      : (isTravel
                            ? 'Traveller Allocation Preview'
                            : 'Participant Allocation Preview'),
                  trailing:
                      '${state.participants.length} ${isRide ? "riders" : (isTravel ? "travellers" : "people")}',
                  iconBg: colors.primarySoftBg,
                  iconFg: colors.primaryFg,
                  iconBorder: colors.primaryBorder,
                ),
                const SizedBox(height: AppSpacing.sm),
                for (var i = 0; i < state.participants.length; i++) ...[
                  if (i > 0) const SizedBox(height: AppSpacing.xs + 2),
                  Builder(
                    builder: (context) {
                      final participant = state.participants[i];
                      final isYou =
                          participant.id == state.currentParticipantId;
                      final claimedCount = session.items
                          .where(
                            (item) =>
                                (!isTravel || !item.isSharedFee) &&
                                state.claims.any(
                                  (c) =>
                                      c.itemId == item.id &&
                                      c.participantId == participant.id,
                                ),
                          )
                          .length;
                      final estSharePaise = _estimateFor(
                        itemsPaiseByParticipant[participant.id] ?? 0,
                        session,
                      );
                      return _ParticipantPreviewCard(
                        participant: participant,
                        isYou: isYou,
                        claimedCount: claimedCount,
                        estimatedSharePaise: estSharePaise,
                        isTravel: isTravel,
                        isRide: isRide,
                        onTap: () => _openParticipantItemsSheet(
                          participant: participant,
                          isYou: isYou,
                          session: session,
                          claims: state.claims,
                          estimatedSharePaise: estSharePaise,
                        ),
                      );
                    },
                  ),
                ],

                const SizedBox(height: AppSpacing.lg),

                // 4. Bill Reconciliation / Trip Summary Card
                _SectionHeader(
                  icon: isRide
                      ? Icons.route_rounded
                      : Icons.receipt_long_rounded,
                  title: isRide
                      ? 'Ride Summary'
                      : (isTravel ? 'Trip Summary' : 'Bill Reconciliation'),
                  iconBg: colors.infoSoftBg,
                  iconFg: colors.infoFg,
                  iconBorder: colors.infoBorder,
                ),
                const SizedBox(height: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: AppRadius.roundedLg,
                    border: Border.all(color: colors.border),
                  ),
                  child: Column(
                    children: [
                      _buildRow(context, 'Subtotal', session.subtotalPaise),
                      _buildRow(context, 'Tax / GST', session.taxPaise),
                      _buildRow(
                        context,
                        'Service Charge',
                        session.serviceChargePaise,
                      ),
                      _buildRow(context, 'Discount', -session.discountPaise),
                      _buildRow(context, 'Round Off', session.roundOffPaise),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.sm,
                        ),
                        child: Divider(height: 1, color: colors.border),
                      ),
                      _buildRow(
                        context,
                        'Final Payable Total',
                        session.totalPaise,
                        isBold: true,
                      ),
                    ],
                  ),
                ),

                if (_errorMessage != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.sm + 4),
                    decoration: BoxDecoration(
                      color: colors.errorSoftBg,
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(color: colors.errorBorder),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: colors.errorFg,
                          size: 18,
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              color: colors.errorFg,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),

          // 5. Sticky Rounded Bottom Finalisation Dock
          DecoratedBox(
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppRadius.xl),
              ),
              border: Border(top: BorderSide(color: colors.border)),
              boxShadow: isDark ? null : AppShadows.floatingSurface,
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md + 4,
                  AppSpacing.sm + 4,
                  AppSpacing.md + 4,
                  AppSpacing.md,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (hasUnclaimed)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: AppSpacing.xs + 2,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 14,
                              color: colors.warningFg,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                isRide
                                    ? 'Assign ${unclaimedItems.length} remaining ${unclaimedItems.length == 1 ? "route" : "routes"} to enable finalisation'
                                    : (isTravel
                                          ? 'Assign ${unclaimedItems.length} remaining ${unclaimedItems.length == 1 ? "ticket" : "tickets"} to enable finalisation'
                                          : 'Resolve ${unclaimedItems.length} unclaimed ${unclaimedItems.length == 1 ? "item" : "items"} to enable finalisation'),
                                textAlign: TextAlign.center,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.warningFg,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ElevatedButton.icon(
                      onPressed: hasUnclaimed ? null : _finalizeBill,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(52),
                        backgroundColor: AppColors.brandPrimary,
                        foregroundColor: AppColors.white,
                        shape: const RoundedRectangleBorder(
                          borderRadius: AppRadius.roundedLg,
                        ),
                      ),
                      icon: const Icon(Icons.verified_rounded, size: 20),
                      label: Text(
                        isRide
                            ? 'Finalise Ride & Generate Shares'
                            : (isTravel
                                  ? 'Finalise Trip & Generate Shares'
                                  : 'Finalise Bill & Generate Shares'),
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  int _estimateFor(int itemsPaise, SessionModel session) {
    if (itemsPaise <= 0 || session.subtotalPaise <= 0) {
      return 0;
    }
    return estimateSharePaise(
      itemsPaise: itemsPaise,
      subtotalPaise: session.subtotalPaise,
      totalPaise: session.totalPaise,
    );
  }

  Widget _buildRow(
    BuildContext context,
    String label,
    int amountPaise, {
    bool isBold = false,
  }) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style:
                  (isBold
                          ? theme.textTheme.titleSmall
                          : theme.textTheme.bodyMedium)
                      ?.copyWith(
                        fontWeight: isBold ? FontWeight.w800 : FontWeight.w500,
                        color: isBold
                            ? colors.textPrimary
                            : colors.textSecondary,
                      ),
            ),
          ),
          Text(
            CurrencyFormatter.formatPaise(amountPaise),
            style:
                (isBold
                        ? theme.textTheme.titleMedium
                        : theme.textTheme.bodyMedium)
                    ?.copyWith(
                      fontWeight: isBold ? FontWeight.w800 : FontWeight.w600,
                      color: isBold ? colors.primaryFg : colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.iconBg,
    required this.iconFg,
    required this.iconBorder,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final Color iconBg;
  final Color iconFg;
  final Color iconBorder;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: iconBg,
            borderRadius: AppRadius.roundedSm,
            border: Border.all(color: iconBorder),
          ),
          child: Icon(icon, size: 17, color: iconFg),
        ),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
              letterSpacing: -0.2,
            ),
          ),
        ),
        if (trailing != null)
          Text(
            trailing!,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.textMuted,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }
}

class _MetricTile extends StatelessWidget {
  const new({
    required this.label,
    required this.amountPaise,
    required this.bgColor,
    required this.fgColor,
  });

  final String label;
  final int amountPaise;
  final Color bgColor;
  final Color fgColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: AppSpacing.xs + 4,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: AppRadius.roundedMd,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            CurrencyFormatter.formatPaise(amountPaise),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: fgColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _ParticipantPreviewCard extends StatelessWidget {
  const new({
    required this.participant,
    required this.isYou,
    required this.claimedCount,
    required this.estimatedSharePaise,
    required this.onTap,
    this.isTravel = false,
    this.isRide = false,
  });

  final ParticipantModel participant;
  final bool isYou;
  final int claimedCount;
  final int estimatedSharePaise;
  final VoidCallback onTap;
  final bool isTravel;
  final bool isRide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isHost = participant.role == ParticipantRole.host;
    final isReady = participant.isSelectionCompleted;

    return Semantics(
      button: true,
      label: isRide
          ? 'View routes assigned to ${participant.displayName}, $claimedCount routes'
          : (isTravel
                ? 'View tickets assigned to ${participant.displayName}, $claimedCount tickets'
                : 'View items claimed by ${participant.displayName}, $claimedCount items'),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: colors.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md - 2,
              vertical: AppSpacing.sm + 4,
            ),
            child: Row(
              children: [
                ParticipantAvatar(
                  seed: participant.avatarSeed,
                  displayName: participant.displayName,
                  isHost: isHost,
                  radius: 20,
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: AppSpacing.xs + 2,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            participant.displayName,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: colors.textPrimary,
                            ),
                          ),
                          if (isYou)
                            Text(
                              '(You)',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.primaryFg,
                              ),
                            ),
                          if (isHost)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colors.warningBadgeBg,
                                borderRadius: AppRadius.roundedSm,
                              ),
                              child: Text(
                                'Host',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: colors.warningFg,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        isRide
                            ? '$claimedCount ${claimedCount == 1 ? "route" : "routes"} assigned · Est. ${CurrencyFormatter.formatPaise(estimatedSharePaise)}'
                            : (isTravel
                                  ? '$claimedCount ${claimedCount == 1 ? "ticket" : "tickets"} assigned · Est. ${CurrencyFormatter.formatPaise(estimatedSharePaise)}'
                                  : '$claimedCount ${claimedCount == 1 ? "item" : "items"} claimed · Est. ${CurrencyFormatter.formatPaise(estimatedSharePaise)}'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textSecondary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.sm,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: isReady ? colors.successSoftBg : colors.infoSoftBg,
                    borderRadius: AppRadius.roundedFull,
                    border: Border.all(
                      color: isReady ? colors.successBorder : colors.infoBorder,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isReady ? Icons.check_rounded : Icons.edit_rounded,
                        size: 12,
                        color: isReady ? colors.successFg : colors.infoFg,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        isReady ? 'Ready' : 'Selecting',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: isReady ? colors.successFg : colors.infoFg,
                        ),
                      ),
                    ],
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
