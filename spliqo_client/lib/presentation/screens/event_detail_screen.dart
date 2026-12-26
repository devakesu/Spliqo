// DEFERRED: Events & Group Trips is marked Coming Soon and gated behind eventsFeatureEnabledProvider.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/constants/feature_flags.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/router/session_destination.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/models/event_models.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/screens/casual_purchase_screen.dart';
import 'package:spliqo/presentation/screens/event_ticket_screen.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/presentation/screens/travel_ride_screen.dart';
import 'package:spliqo/presentation/screens/travel_transit_screen.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/contact_picker_sheet.dart';
import 'package:spliqo/presentation/widgets/event_add_expense_sheet.dart';
import 'package:spliqo/presentation/widgets/event_invite_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/presentation/widgets/upi_payment_sheet.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';
import 'package:spliqo/state/event_realtime.dart';
import 'package:uuid/uuid.dart';

/// Multi-Expense Event Detail screen featuring:
/// - Compact top-right Invite QR & icon-only Settings button
/// - Trust UX **Net Balance cards** (`Paid ₹X − Share ₹Y = ±₹Z`) right above transfers
/// - Live Realtime updates via [EventRealtimeWatcher]
/// - Settle Event (Debt Simplification / Pairwise toggle) + Reopen guard
/// - UPI hand-off via [UpiPaymentSheet] + pinned amount notification + payee Confirm/Reject
class EventDetailScreen extends ConsumerStatefulWidget {
  const new({required this.eventId, super.key});

  final String eventId;

  @override
  ConsumerState<EventDetailScreen> createState() => _EventDetailScreenState();
}

class _EventDetailScreenState extends ConsumerState<EventDetailScreen> {
  static const Uuid _uuid = Uuid();
  EventRealtimeWatcher? _realtime;
  bool _isMutating = false;

  @override
  void initState() {
    super.initState();
    // DEFERRED: Skip live sockets while Events & Group Trips is gated off.
    if (!ref.read(eventsFeatureEnabledProvider)) {
      return;
    }
    _realtime = EventRealtimeWatcher(
      client: tryReadEventSupabaseClient(ref),
      channelName: 'event_detail_${widget.eventId}',
      eventId: widget.eventId,
      onRefresh: () async {
        if (!mounted) {
          return;
        }
        ref.invalidate(eventDetailProvider(widget.eventId));
        await ref.read(eventDetailProvider(widget.eventId).future);
      },
    )..start();
  }

  @override
  void dispose() {
    _realtime?.dispose();
    super.dispose();
  }

  void _refresh() {
    ref
      ..invalidate(eventDetailProvider(widget.eventId))
      ..invalidate(eventsHubProvider);
  }

  Future<void> _openAddExpense(EventDetailModel ev) async {
    final choice = await EventAddExpenseSheet.show(
      context,
      eventTitle: ev.title,
    );
    if (choice == null || !mounted) {
      return;
    }
    final router = GoRouter.maybeOf(context);
    switch (choice) {
      case EventExpenseChoice.casualPurchase:
        final args = CasualPurchaseRouteArgs(
          eventId: ev.id,
          eventTitle: ev.title,
        );
        if (router != null) {
          await router.push(AppRoutes.otherPurchase, extra: args);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => CasualPurchaseScreen(args: args),
            ),
          );
        }
      case EventExpenseChoice.eventTicket:
        final args = EventTicketRouteArgs(eventId: ev.id, eventTitle: ev.title);
        if (router != null) {
          await router.push(AppRoutes.otherTickets, extra: args);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => EventTicketScreen(args: args),
            ),
          );
        }
      case EventExpenseChoice.food:
        final args = FoodBillRouteArgs(
          mode: FoodBillEntryMode.manual,
          eventId: ev.id,
          eventTitle: ev.title,
        );
        if (router != null) {
          await router.push(AppRoutes.foodBill, extra: args);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => FoodBillFormScreen(args: args),
            ),
          );
        }
      case EventExpenseChoice.travelRide:
        final args = TravelRideRouteArgs(eventId: ev.id, eventTitle: ev.title);
        if (router != null) {
          await router.push(AppRoutes.travelRide, extra: args);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TravelRideScreen(args: args),
            ),
          );
        }
      case EventExpenseChoice.travelTransit:
        final args = TravelTransitRouteArgs(
          mode: TravelEntryMode.manual,
          eventId: ev.id,
          eventTitle: ev.title,
        );
        if (router != null) {
          await router.push(AppRoutes.travelTransit, extra: args);
        } else {
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => TravelTransitScreen(args: args),
            ),
          );
        }
    }
    if (mounted) {
      _refresh();
    }
  }

  Future<bool?> _confirm(String title, String message, String cta) {
    return showSpliqoDialog<bool>(
      context: context,
      builder: (ctx) => SpliqoDialog(
        title: title,
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(cta),
          ),
        ],
      ),
    );
  }

  Future<void> _settleEvent(EventDetailModel ev) async {
    final ok = await _confirm(
      'Settle "${ev.title}"?',
      ev.simplifyDebts
          ? 'This locks expenses and generates ${ev.previewTransfers.length} simplified UPI transfer(s).'
          : 'This locks expenses and generates ${ev.previewTransfers.length} direct pairwise transfer(s).',
      'Settle Event',
    );
    if (ok != true || !mounted) {
      return;
    }
    setState(() => _isMutating = true);
    try {
      await ref
          .read(eventRepositoryProvider)
          .settleEvent(eventId: ev.id, idempotencyKey: _uuid.v4());
      unawaited(HapticFeedbackService.impact());
      _refresh();
      if (mounted) {
        SpliqoToast.success(context, 'Event transfers generated.');
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isMutating = false);
      }
    }
  }

  Future<void> _reopenEvent(EventDetailModel ev) async {
    final ok = await _confirm(
      'Reopen Event?',
      'Unpaid transfers will be cleared so you can add more expenses.',
      'Reopen',
    );
    if (ok != true || !mounted) {
      return;
    }
    setState(() => _isMutating = true);
    try {
      await ref.read(eventRepositoryProvider).reopenEvent(ev.id);
      _refresh();
      if (mounted) {
        SpliqoToast.info(context, 'Event reopened.');
      }
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isMutating = false);
      }
    }
  }

  Future<void> _toggleSimplifyDebts(EventDetailModel ev) async {
    setState(() => _isMutating = true);
    try {
      await ref
          .read(eventRepositoryProvider)
          .updateEvent(eventId: ev.id, simplifyDebts: !ev.simplifyDebts);
      _refresh();
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    } finally {
      if (mounted) {
        setState(() => _isMutating = false);
      }
    }
  }

  Future<void> _addMembers(EventDetailModel ev) async {
    final picked = await ContactPickerSheet.show(
      context,
      existingNamesLower: {
        for (final m in ev.members) m.displayName.trim().toLowerCase(),
      },
      maxAddCount: (30 - ev.members.length).clamp(0, 30),
      title: 'Add Event Members',
      emptyActionLabel: 'Select Members',
      manualSubmitLabel: 'Add Member',
    );
    if (picked == null || picked.isEmpty || !mounted) {
      return;
    }
    final valid = [
      for (final c in picked)
        if (c.phoneNumber.isNotEmpty)
          (displayName: c.displayName, phoneNumber: c.phoneNumber),
    ];
    if (valid.isEmpty) {
      return;
    }
    try {
      await ref
          .read(eventRepositoryProvider)
          .addMembers(eventId: ev.id, members: valid);
      _refresh();
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    }
  }

  Future<void> _payTransfer(EventSettlementModel es) async {
    try {
      final intentModel = await ref
          .read(eventRepositoryProvider)
          .getSettlementPaymentIntent(
            eventId: widget.eventId,
            settlementId: es.id,
          );
      if (!mounted) {
        return;
      }
      final paymentIntent = PaymentIntentModel(
        payeeName: intentModel.payeeName,
        payoutMethodType: PayoutMethodType.fromString(
          intentModel.payoutMethodType,
        ),
        payoutMethodValue: intentModel.payoutMethodValue,
        amountPaise: intentModel.amountPaise,
        formattedAmount: intentModel.formattedAmount,
        referenceCode: intentModel.referenceCode,
      );
      unawaited(
        ref
            .read(paymentAssistServiceProvider)
            .showPaymentNotification(
              sessionId: es.id,
              headerLabel: buildPaymentNotificationHeader(
                isPayToHost: true,
                payeeName: es.toName,
                referenceCode: intentModel.referenceCode,
              ),
              formattedAmount: CurrencyFormatter.formatPaise(es.amountPaise),
              subtitle: 'Open your UPI app & enter exact amount',
            ),
      );
      await UpiPaymentSheet.show(
        context,
        sessionId: es.id,
        mode: UpiPaymentSheetMode.payToHost,
        amountPaise: es.amountPaise,
        referenceCode: intentModel.referenceCode,
        payeeName: es.toName,
        intent: paymentIntent,
        onMarkPaid: () async {
          await ref
              .read(eventRepositoryProvider)
              .markSettlementPaid(eventId: widget.eventId, settlementId: es.id);
          _refresh();
        },
      );
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.warning(context, f.message);
      }
    }
  }

  Future<void> _confirmTransfer(EventSettlementModel es, String action) async {
    final label = action == 'confirm_paid' ? 'Confirm Paid' : 'Reject Payment';
    final ok = await _confirm(
      '$label?',
      action == 'confirm_paid'
          ? 'Mark ${CurrencyFormatter.formatPaise(es.amountPaise)} from ${es.fromName} as received?'
          : 'Send this payment back to unpaid for ${es.fromName}?',
      label,
    );
    if (ok != true || !mounted) {
      return;
    }
    try {
      await ref
          .read(eventRepositoryProvider)
          .confirmSettlement(
            eventId: widget.eventId,
            settlementId: es.id,
            action: action,
          );
      _refresh();
    } on Failure catch (f) {
      if (mounted) {
        SpliqoToast.error(context, f.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    // DEFERRED: Events & Group Trips is marked Coming Soon; do not invoke eventDetailProvider.
    if (!ref.watch(eventsFeatureEnabledProvider)) {
      return Scaffold(
        appBar: const SpliqoTabHeader(
          title: AppStrings.othersSubEventsTitle,
          subtitle: AppStrings.comingSoonBadge,
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Container(
                padding: const EdgeInsets.all(AppSpacing.xl),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: AppRadius.roundedXl,
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.celebration_rounded,
                      color: colors.berryFg,
                      size: 36,
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Text(
                      AppStrings.comingSoonBadge,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.warningFg,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      AppStrings.eventsComingSoonMessage,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    FilledButton(
                      onPressed: () {
                        final nav = Navigator.maybeOf(context);
                        if (nav != null && nav.canPop()) {
                          nav.pop();
                        } else {
                          GoRouter.maybeOf(context)?.go(AppRoutes.home);
                        }
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: colors.actionBerryBg,
                        foregroundColor: AppColors.white,
                        minimumSize: const Size(120, 48),
                      ),
                      child: const Text(
                        'Back',
                        style: TextStyle(fontWeight: FontWeight.w800),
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
    final currentUid = ref.read(authNotifierProvider).user?.id;
    final detailAsync = ref.watch(eventDetailProvider(widget.eventId));

    return detailAsync.when(
      skipLoadingOnReload: true,
      loading: () => Scaffold(
        appBar: const SpliqoTabHeader(title: 'Event'),
        body: Center(child: SpliqoProgressIndicator(color: colors.berryFg)),
      ),
      error: (_, _) => Scaffold(
        appBar: const SpliqoTabHeader(title: 'Event'),
        body: Center(
          child: TextButton(
            onPressed: _refresh,
            child: const Text('Could not load event. Tap to retry.'),
          ),
        ),
      ),
      data: (ev) {
        final canSettle =
            ev.isOrganizer &&
            ev.status == EventStatus.open &&
            ev.finalizedSessionCount > 0 &&
            ev.unresolvedSessionCount == 0 &&
            ev.members.length >= 2;
        final statusText = ev.status == EventStatus.open
            ? (ev.unresolvedSessionCount > 0
                  ? '${ev.unresolvedSessionCount} expense(s) still open'
                  : (ev.finalizedSessionCount == 0
                        ? 'Add an expense to start'
                        : '${ev.previewTransfers.length} transfer(s) ready'))
            : (ev.status == EventStatus.settling
                  ? '${ev.paidSettlementCount}/${ev.totalSettlementCount} settled'
                  : 'All settled');

        return Scaffold(
          appBar: SpliqoTabHeader(
            title: ev.title,
            subtitle: ev.simplifyDebts ? 'Simplified debts' : 'Pairwise debts',
            trailing: ev.isOrganizer && ev.status == EventStatus.open
                ? IconButton(
                    tooltip: 'Toggle simplify debts',
                    onPressed: _isMutating
                        ? null
                        : () => unawaited(_toggleSimplifyDebts(ev)),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    icon: Icon(
                      ev.simplifyDebts
                          ? Icons.hub_rounded
                          : Icons.swap_horiz_rounded,
                      color: colors.berryFg,
                    ),
                  )
                : null,
          ),
          bottomNavigationBar: ev.status == EventStatus.open
              ? SubscriptionStickyBottomBar(
                  statusIcon: canSettle
                      ? Icons.check_circle_rounded
                      : Icons.info_outline_rounded,
                  statusColor: canSettle ? colors.primaryFg : colors.warningFg,
                  statusText: statusText,
                  amountPaise: ev.totalSpendPaise,
                  buttonLabel: ev.isOrganizer ? 'Settle Event' : 'Add Expense',
                  buttonIcon: ev.isOrganizer
                      ? Icons.done_all_rounded
                      : Icons.add_rounded,
                  buttonColor: colors.actionBerryBg,
                  isBusy: _isMutating,
                  onPressed: ev.isOrganizer
                      ? (canSettle ? () => unawaited(_settleEvent(ev)) : null)
                      : () => unawaited(_openAddExpense(ev)),
                )
              : null,
          body: RefreshIndicator(
            onRefresh: () async {
              _refresh();
              await ref.read(eventDetailProvider(widget.eventId).future);
            },
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayout.maxContentWidth,
                ),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppLayout.pageHorizontalPadding,
                    AppSpacing.md,
                    AppLayout.pageHorizontalPadding,
                    AppSpacing.xl,
                  ),
                  children: [
                    // Hero card
                    Container(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        borderRadius: AppRadius.roundedXl,
                        border: Border.all(color: colors.berryBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: colors.berrySoftBg,
                                  borderRadius: AppRadius.roundedMd,
                                ),
                                child: Icon(
                                  eventIconForKey(ev.iconKey),
                                  color: colors.berryFg,
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm + 4),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ev.title,
                                      style: theme.textTheme.titleLarge
                                          ?.copyWith(
                                            fontWeight: FontWeight.w900,
                                            color: colors.textPrimary,
                                          ),
                                    ),
                                    Text(
                                      '${ev.sessions.length} expenses · ${ev.members.length} members',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.textSecondary,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              if (ev.status == EventStatus.open)
                                IconButton.filledTonal(
                                  tooltip: 'Invite QR',
                                  onPressed: () => EventInviteSheet.show(
                                    context,
                                    eventId: ev.id,
                                    eventTitle: ev.title,
                                  ),
                                  style: IconButton.styleFrom(
                                    minimumSize: const Size(48, 48),
                                    backgroundColor: colors.berrySoftBg,
                                    foregroundColor: colors.berryFg,
                                  ),
                                  icon: const Icon(Icons.qr_code_2_rounded),
                                ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.md),
                          Row(
                            children: [
                              AnimatedPaiseCounter(
                                amountPaise: ev.totalSpendPaise,
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  color: colors.textPrimary,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              SubscriptionStatusPill(
                                label: ev.status.name.toUpperCase(),
                                bg: ev.status == EventStatus.settled
                                    ? colors.successSoftBg
                                    : colors.berrySoftBg,
                                fg: ev.status == EventStatus.settled
                                    ? colors.successFg
                                    : colors.berryFg,
                              ),
                            ],
                          ),
                          if (ev.status == EventStatus.open) ...[
                            const SizedBox(height: AppSpacing.sm + 4),
                            Row(
                              children: [
                                Expanded(
                                  child: ElevatedButton.icon(
                                    onPressed: () =>
                                        unawaited(_openAddExpense(ev)),
                                    style: ElevatedButton.styleFrom(
                                      minimumSize: const Size.fromHeight(44),
                                      backgroundColor: colors.actionBerryBg,
                                      foregroundColor: AppColors.white,
                                      shape: const RoundedRectangleBorder(
                                        borderRadius: AppRadius.roundedMd,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.add_rounded,
                                      size: 18,
                                    ),
                                    label: const Text(
                                      'Add Expense',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                                if (ev.isOrganizer) ...[
                                  const SizedBox(width: AppSpacing.xs + 2),
                                  OutlinedButton.icon(
                                    onPressed: () => unawaited(_addMembers(ev)),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(48, 44),
                                      shape: const RoundedRectangleBorder(
                                        borderRadius: AppRadius.roundedMd,
                                      ),
                                    ),
                                    icon: const Icon(
                                      Icons.person_add_alt_1_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Add'),
                                  ),
                                ],
                              ],
                            ),
                          ],
                          if (ev.status == EventStatus.settling &&
                              ev.isOrganizer) ...[
                            const SizedBox(height: AppSpacing.sm),
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () => unawaited(_reopenEvent(ev)),
                                icon: const Icon(Icons.undo_rounded, size: 16),
                                label: const Text('Reopen Event'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // TRUST UX: Net Balance Cards right above transfers
                    SubscriptionSectionCard(
                      icon: Icons.account_balance_rounded,
                      iconColor: colors.primaryFg,
                      title: 'Net Balances',
                      trailing: SubscriptionStatusPill(
                        label: ev.status == EventStatus.open
                            ? 'Estimated'
                            : 'Final',
                        bg: ev.status == EventStatus.open
                            ? colors.warningSoftBg
                            : colors.successSoftBg,
                        fg: ev.status == EventStatus.open
                            ? colors.warningFg
                            : colors.successFg,
                      ),
                      child: Column(
                        children: [
                          for (final nb in ev.netBalances) ...[
                            _NetBalanceRow(nb: nb, colors: colors),
                            if (nb != ev.netBalances.last)
                              const SizedBox(height: AppSpacing.xs + 2),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    // Transfers (Final when settling/settled, Preview when open)
                    if (ev.status == EventStatus.open &&
                        ev.previewTransfers.isNotEmpty) ...[
                      SubscriptionSectionCard(
                        icon: Icons.hub_rounded,
                        iconColor: colors.berryFg,
                        title: ev.simplifyDebts
                            ? 'Preview · ${ev.previewTransfers.length} Simplified Transfer(s)'
                            : 'Preview · ${ev.previewTransfers.length} Pairwise Transfer(s)',
                        child: Column(
                          children: [
                            for (final t in ev.previewTransfers) ...[
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(
                                  '${t.fromName} → ${t.toName}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                trailing: Text(
                                  CurrencyFormatter.formatPaise(t.amountPaise),
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: colors.berryFg,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],
                    if (ev.status != EventStatus.open &&
                        ev.settlements.isNotEmpty) ...[
                      SubscriptionSectionCard(
                        icon: Icons.swap_horiz_rounded,
                        iconColor: colors.warningFg,
                        title: ev.simplifyDebts
                            ? 'Simplified Transfers (${ev.settlements.length})'
                            : 'Direct Transfers (${ev.settlements.length})',
                        child: Column(
                          children: [
                            for (final es in ev.settlements) ...[
                              _EventSettlementTile(
                                es: es,
                                currentUid: currentUid,
                                isOrganizer: ev.isOrganizer,
                                colors: colors,
                                onPay: () => unawaited(_payTransfer(es)),
                                onConfirm: () => unawaited(
                                  _confirmTransfer(es, 'confirm_paid'),
                                ),
                                onReject: () => unawaited(
                                  _confirmTransfer(es, 'reject_unpaid'),
                                ),
                              ),
                              if (es != ev.settlements.last)
                                const SizedBox(height: AppSpacing.sm),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.md),
                    ],

                    // Linked Expenses
                    SubscriptionSectionCard(
                      icon: Icons.receipt_long_rounded,
                      iconColor: colors.infoFg,
                      title: 'Expenses (${ev.sessions.length})',
                      child: ev.sessions.isEmpty
                          ? Text(
                              'No expenses logged yet. Tap Add Expense above.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            )
                          : Column(
                              children: [
                                for (final s in ev.sessions) ...[
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    leading: Container(
                                      width: 38,
                                      height: 38,
                                      decoration: BoxDecoration(
                                        color: colors.infoSoftBg,
                                        borderRadius: AppRadius.roundedSm,
                                      ),
                                      child: Icon(
                                        SessionTerminology(
                                          s.category,
                                          billMetadata: s.billMetadata,
                                        ).categoryIcon,
                                        color: colors.infoFg,
                                        size: 20,
                                      ),
                                    ),
                                    title: Text(
                                      s.title,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    subtitle: Text(
                                      'Paid by ${s.hostDisplayName} · ${s.status.name.toUpperCase()}',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: colors.textSecondary,
                                          ),
                                    ),
                                    trailing: Text(
                                      CurrencyFormatter.formatPaise(
                                        s.totalPaise,
                                      ),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    onTap: () async {
                                      await pushSessionDestination(
                                        context,
                                        sessionDestinationRoute(
                                          sessionId: s.sessionId,
                                          category: s.category,
                                          status: s.status,
                                          isHost: s.hostId == currentUid,
                                        ),
                                      );
                                      if (mounted) {
                                        _refresh();
                                      }
                                    },
                                  ),
                                ],
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _NetBalanceRow extends StatelessWidget {
  const new({required this.nb, required this.colors});

  final EventNetBalanceModel nb;
  final AppSemanticColors colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isPos = nb.netPaise > 0;
    final isNeg = nb.netPaise < 0;
    final color = isPos
        ? colors.successFg
        : (isNeg ? colors.errorFg : colors.textSecondary);
    final signPrefix = isPos ? '+' : '';

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 2),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedMd,
      ),
      child: Row(
        children: [
          ParticipantAvatar(
            seed: nb.memberId,
            displayName: nb.displayName,
            radius: 17,
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  nb.displayName,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
                Text(
                  'Paid ${CurrencyFormatter.formatPaise(nb.paidPaise)} − Share ${CurrencyFormatter.formatPaise(nb.consumedPaise)}',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '$signPrefix${CurrencyFormatter.formatPaise(nb.netPaise)}',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w900,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

class _EventSettlementTile extends StatelessWidget {
  const new({
    required this.es,
    required this.currentUid,
    required this.isOrganizer,
    required this.colors,
    required this.onPay,
    required this.onConfirm,
    required this.onReject,
  });

  final EventSettlementModel es;
  final String? currentUid;
  final bool isOrganizer;
  final AppSemanticColors colors;
  final VoidCallback onPay;
  final VoidCallback onConfirm;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDebtor = currentUid != null && es.fromUserId == currentUid;
    final canConfirm = es.toUserId != null
        ? (currentUid != null && es.toUserId == currentUid)
        : isOrganizer;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(
          color: es.payStatus == PayStatus.paid
              ? colors.successBorder
              : colors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${es.fromName} → ${es.toName}',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              Text(
                CurrencyFormatter.formatPaise(es.amountPaise),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Row(
            children: [
              SubscriptionStatusPill(
                label: switch (es.payStatus) {
                  PayStatus.paid => 'Paid',
                  PayStatus.pending => 'Waiting for confirmation',
                  PayStatus.unpaid => 'Unpaid',
                },
                bg: switch (es.payStatus) {
                  PayStatus.paid => colors.successSoftBg,
                  PayStatus.pending => colors.warningSoftBg,
                  PayStatus.unpaid => colors.errorSoftBg,
                },
                fg: switch (es.payStatus) {
                  PayStatus.paid => colors.successFg,
                  PayStatus.pending => colors.warningFg,
                  PayStatus.unpaid => colors.errorFg,
                },
              ),
              const Spacer(),
              if (isDebtor && es.payStatus == PayStatus.unpaid)
                ElevatedButton(
                  onPressed: onPay,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(84, 38),
                    backgroundColor: colors.actionBerryBg,
                    foregroundColor: AppColors.white,
                  ),
                  child: const Text('Pay'),
                ),
              if (canConfirm && es.payStatus != PayStatus.paid) ...[
                if (es.payStatus == PayStatus.pending)
                  TextButton(onPressed: onReject, child: const Text('Reject')),
                ElevatedButton(
                  onPressed: onConfirm,
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(84, 38),
                    backgroundColor: colors.actionPrimaryBg,
                    foregroundColor: AppColors.white,
                  ),
                  child: const Text('Confirm'),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
