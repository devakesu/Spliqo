import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/data/repositories/others_repository.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/event_detail_screen.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/participant_items_sheet.dart';
import 'package:spliqo/presentation/widgets/settlement_share_sheet.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/presentation/widgets/upi_payment_sheet.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:uuid/uuid.dart';

/// Screen 4: Immutable Final Shares & Settlement (STANDARDS.md §3.6 & §11).
///
/// Features:
/// - 3-choice participant settlement: Pay to Host, Pay Directly to Restaurant,
///   and Pay to Host Later (saved & indexed for future pending-payments view).
/// - Installed UPI app launcher (home screen only) + private pinned amount
///   reminder notification that auto-clears once host confirms `paid`.
/// - Privacy-safe participants view for non-hosts (host explicitly badged
///   `Paid Restaurant` / `Paid Provider`, never leaking other guests' settlement amounts/statuses).
/// - Host settlement progress hero, payout reminder, and confirm/reject actions.
class SettlementScreen extends ConsumerStatefulWidget {
  const new({required this.sessionId, super.key});

  final String sessionId;

  @override
  ConsumerState<SettlementScreen> createState() => _SettlementScreenState();
}

enum _SettlementBusyAction {
  payToHost,
  payDirect,
  payLater,
  hostConfirm,
  hostReject,
}

class _SettlementScreenState extends ConsumerState<SettlementScreen>
    with WidgetsBindingObserver {
  _SettlementBusyAction? _busyAction;
  String? _busyParticipantId;
  bool get _isBusy => _busyAction != null;
  bool _checkedHostPayout = false;
  bool _hasRedirectedHome = false;
  String? _errorMessage;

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

  void _maybeCheckHostPayout(bool isHost) {
    if (!isHost || _checkedHostPayout) {
      return;
    }
    _checkedHostPayout = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        final existing = ref.read(payoutProfileProvider);
        if (existing.profile == null && !existing.isLoading) {
          unawaited(ref.read(payoutProfileProvider.notifier).loadProfile());
        }
      }
    });
  }

  Future<void> _startPayToHost(SessionRoomState state) async {
    final currentSettlement = state.currentSettlement;
    if (currentSettlement == null || _isBusy) {
      return;
    }
    unawaited(HapticFeedbackService.impact());
    setState(() {
      _busyAction = _SettlementBusyAction.payToHost;
      _errorMessage = null;
    });

    try {
      final repo = ref.read(paymentRepositoryProvider);
      if (currentSettlement.payPreference != PayPreference.payToHost) {
        await repo.updatePaymentPreference(
          sessionId: widget.sessionId,
          preference: PayPreference.payToHost,
        );
        await ref
            .read(sessionRoomProvider(widget.sessionId).notifier)
            .refresh();
        ref.invalidate(activeSessionsProvider);
      }
      final intent = await repo.getPaymentIntent(widget.sessionId);
      if (!mounted) {
        return;
      }
      setState(() => _busyAction = null);
      // Start pinned Live-Activity payment reminder as soon as user chooses Pay to Host.
      // SECURITY: Never include raw UPI ID or phone number in notification fields.
      if (intent.amountPaise > 0) {
        unawaited(
          ref
              .read(paymentAssistServiceProvider)
              .showPaymentNotification(
                sessionId: widget.sessionId,
                headerLabel: buildPaymentNotificationHeader(
                  isPayToHost: true,
                  payeeName: intent.payeeName,
                  referenceCode: intent.referenceCode,
                ),
                formattedAmount: CurrencyFormatter.formatPaise(
                  intent.amountPaise,
                ),
                subtitle: 'Open your UPI app & enter exact amount',
              ),
        );
      }
      await UpiPaymentSheet.show(
        context,
        sessionId: widget.sessionId,
        mode: UpiPaymentSheetMode.payToHost,
        amountPaise: intent.amountPaise,
        referenceCode: intent.referenceCode,
        payeeName: intent.payeeName,
        intent: intent,
        onMarkPaid: _markPaid,
      );
    } on Failure catch (f) {
      if (mounted) {
        setState(() {
          _busyAction = null;
          _errorMessage = f.message;
        });
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'settlement_load_payment_details');
      if (mounted) {
        setState(() {
          _busyAction = null;
          _errorMessage =
              'Could not load host payment details. Please try again.';
        });
      }
    }
  }

  Future<void> _startPayRestaurant(SessionRoomState state) async {
    final currentSettlement = state.currentSettlement;
    if (currentSettlement == null || _isBusy) {
      return;
    }
    final terms = SessionTerminology(
      state.session?.category ?? SessionCategory.food,
      billMetadata: state.session?.billMetadata ?? const <String, String>{},
    );
    final isTravel = terms.isTravel;
    final isRide = terms.isRide;
    unawaited(HapticFeedbackService.impact());
    setState(() {
      _busyAction = _SettlementBusyAction.payDirect;
      _errorMessage = null;
    });

    try {
      final repo = ref.read(paymentRepositoryProvider);
      if (currentSettlement.payPreference != PayPreference.payRestaurant) {
        await repo.updatePaymentPreference(
          sessionId: widget.sessionId,
          preference: PayPreference.payRestaurant,
        );
        await ref
            .read(sessionRoomProvider(widget.sessionId).notifier)
            .refresh();
        ref.invalidate(activeSessionsProvider);
      }
      if (!mounted) {
        return;
      }
      setState(() => _busyAction = null);
      final amountPaise = currentSettlement.finalAmountPaise ?? 0;
      final referenceCode = buildPaymentReference(widget.sessionId);
      // Start pinned Live-Activity payment reminder as soon as user chooses direct pay.
      if (amountPaise > 0) {
        unawaited(
          ref
              .read(paymentAssistServiceProvider)
              .showPaymentNotification(
                sessionId: widget.sessionId,
                headerLabel: buildPaymentNotificationHeader(
                  isPayToHost: false,
                  payeeName: state.hostDisplayName,
                  referenceCode: referenceCode,
                  isTravel: isTravel,
                ),
                formattedAmount: CurrencyFormatter.formatPaise(amountPaise),
                subtitle:
                    'Enter exact amount in your UPI app for ${terms.directPayeeDetailedLower}',
              ),
        );
      }
      await UpiPaymentSheet.show(
        context,
        sessionId: widget.sessionId,
        mode: UpiPaymentSheetMode.payRestaurant,
        amountPaise: amountPaise,
        referenceCode: referenceCode,
        payeeName: state.hostDisplayName,
        onMarkPaid: _markPaid,
        isTravel: isTravel,
        isRide: isRide,
      );
    } on Failure catch (f) {
      if (mounted) {
        setState(() {
          _busyAction = null;
          _errorMessage = f.message;
        });
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'settlement_select_direct_payee');
      if (mounted) {
        setState(() {
          _busyAction = null;
          _errorMessage =
              'Could not select ${terms.directPayeeDetailedLower} payment. Please try again.';
        });
      }
    }
  }

  bool _areAllNonHostPaid(SessionRoomState state) {
    final guests = state.participants
        .where((p) => p.role != ParticipantRole.host)
        .toList();
    if (guests.isEmpty) {
      return false;
    }
    return guests.every((p) {
      final s = _settlementFor(state.settlements, p.id);
      return s?.payStatus == PayStatus.paid;
    });
  }

  int _hostParticipantSortRank(
    ParticipantModel participant,
    SettlementModel? settlement,
  ) {
    if (participant.role == ParticipantRole.host) {
      return 4;
    }
    final status = settlement?.payStatus ?? PayStatus.unpaid;
    final pref = settlement?.payPreference ?? PayPreference.undecided;
    if (status == PayStatus.paid) {
      return 3;
    }
    if (pref == PayPreference.payLater) {
      return 0;
    }
    if (status == PayStatus.pending) {
      return 1;
    }
    return 2;
  }

  void _redirectHome({String? message}) {
    if (!mounted || _hasRedirectedHome) {
      return;
    }
    _hasRedirectedHome = true;
    ref
      ..invalidate(activeSessionsProvider)
      ..invalidate(hostDraftSessionsProvider);

    if (message != null) {
      SpliqoToast.success(context, message);
    }

    final router = GoRouter.maybeOf(context);
    if (router != null) {
      Navigator.of(context).popUntil((route) => route is! PopupRoute);
      router.go(AppRoutes.home);
    } else {
      final nav = Navigator.of(context);
      if (nav.canPop()) {
        nav.popUntil((route) => route.isFirst);
      }
    }
  }

  Future<void> _confirmPayLater(String hostName) async {
    if (_isBusy) {
      return;
    }
    final confirmed = await _showActionDialog(
      icon: Icons.schedule_rounded,
      iconBg: AppSemanticColors.of(context).tealSoftBg,
      iconBorder: AppSemanticColors.of(context).tealBorder,
      iconColor: AppSemanticColors.of(context).tealFg,
      title: 'Pay $hostName later?',
      message: 'We will save your final share as Pay Later so you can settle it anytime from your pending payments.',
      cancelLabel: 'Cancel',
      confirmLabel: 'Save for Later',
      confirmColor: AppSemanticColors.of(context).actionTealBg,
    );
    if (confirmed != true || !mounted) {
      return;
    }

    unawaited(HapticFeedbackService.impact());
    setState(() {
      _busyAction = _SettlementBusyAction.payLater;
      _errorMessage = null;
    });
    try {
      final repo = ref.read(paymentRepositoryProvider);
      await repo.updatePaymentPreference(
        sessionId: widget.sessionId,
        preference: PayPreference.payLater,
      );
      await ref.read(sessionRoomProvider(widget.sessionId).notifier).refresh();
      if (mounted) {
        setState(() => _busyAction = null);
        _redirectHome(message: 'Saved as Pay Later.');
      }
    } on Failure catch (f) {
      if (mounted) {
        setState(() {
          _busyAction = null;
          _errorMessage = f.message;
        });
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'settlement_save_pay_later');
      if (mounted) {
        setState(() {
          _busyAction = null;
          _errorMessage =
              'Could not save pay later preference. Please try again.';
        });
      }
    }
  }

  Future<void> _markPaid() async {
    unawaited(HapticFeedbackService.impact());
    final repo = ref.read(paymentRepositoryProvider);
    await repo.markPaymentPending(
      widget.sessionId,
      idempotencyKey: const Uuid().v4(),
    );
    await ref.read(sessionRoomProvider(widget.sessionId).notifier).refresh();
    if (mounted) {
      ref.invalidate(activeSessionsProvider);
    }
  }

  Future<void> _hostConfirm(String participantId, String action) async {
    if (_isBusy) {
      return;
    }
    setState(() {
      _busyAction = action == 'reject_unpaid'
          ? _SettlementBusyAction.hostReject
          : _SettlementBusyAction.hostConfirm;
      _busyParticipantId = participantId;
      _errorMessage = null;
    });
    unawaited(HapticFeedbackService.impact());

    try {
      final repo = ref.read(paymentRepositoryProvider);
      await repo.confirmPayment(
        sessionId: widget.sessionId,
        targetParticipantId: participantId,
        action: action,
        idempotencyKey: const Uuid().v4(),
      );
      await ref.read(sessionRoomProvider(widget.sessionId).notifier).refresh();
      if (mounted) {
        ref.invalidate(activeSessionsProvider);
      }
      if (mounted) {
        setState(() {
          _busyAction = null;
          _busyParticipantId = null;
        });
        final updatedState = ref.read(sessionRoomProvider(widget.sessionId));
        if (action == 'confirm_paid') {
          if (_areAllNonHostPaid(updatedState)) {
            SpliqoToast.success(context, 'All shares settled!');
          } else {
            SpliqoToast.success(context, 'Payment confirmed.');
          }
        } else {
          SpliqoToast.info(context, 'Marked back as unpaid.');
        }
      }
    } on Failure catch (f) {
      if (mounted) {
        setState(() {
          _busyAction = null;
          _busyParticipantId = null;
          _errorMessage = f.message;
        });
      }
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'settlement_host_action');
      if (mounted) {
        setState(() {
          _busyAction = null;
          _busyParticipantId = null;
          _errorMessage = 'Host action failed. Please try again.';
        });
      }
    }
  }

  Future<void> _showRejectDialog(
    String participantId,
    String displayName,
  ) async {
    if (_isBusy) {
      return;
    }
    final colors = AppSemanticColors.of(context);
    final confirmed = await _showActionDialog(
      icon: Icons.warning_amber_rounded,
      iconBg: colors.errorSoftBg,
      iconBorder: colors.errorBorder,
      iconColor: colors.errorFg,
      title: 'Reject Payment?',
      message:
          'Mark $displayName back to Unpaid? Use this if funds did not arrive or could not be verified.',
      cancelLabel: 'Cancel',
      confirmLabel: 'Reject to Unpaid',
      confirmColor: colors.actionErrorBg,
    );
    if (confirmed == true) {
      await _hostConfirm(participantId, 'reject_unpaid');
    }
  }

  Future<void> _showManualMarkPaidDialog(
    String participantId,
    String displayName,
    int amountPaise, {
    PayPreference? payPreference,
    bool isPendingConfirmation = false,
    SessionCategory category = SessionCategory.food,
  }) async {
    if (_isBusy) {
      return;
    }
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final subtitle = isPendingConfirmation
        ? (payPreference == PayPreference.payRestaurant
              ? 'Confirm they paid the ${SessionTerminology(category).directPayeeDetailedLower} directly.'
              : 'Confirm this amount arrived in your account.')
        : 'Confirm you received this via cash or offline transfer.';
    final confirmed = await _showActionDialog(
      icon: Icons.check_circle_outline_rounded,
      iconBg: colors.successSoftBg,
      iconBorder: colors.successBorder,
      iconColor: colors.successFg,
      title: isPendingConfirmation ? 'Confirm Payment?' : 'Mark as Paid?',
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm + 6,
            ),
            decoration: BoxDecoration(
              color: colors.successSoftBg,
              borderRadius: AppRadius.roundedLg,
              border: Border.all(color: colors.successBorder),
            ),
            child: Column(
              children: [
                Text(
                  CurrencyFormatter.formatPaise(amountPaise),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w900,
                    color: colors.successFg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(height: 4),
                Text.rich(
                  TextSpan(
                    text: 'from ',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colors.textSecondary,
                    ),
                    children: [
                      TextSpan(
                        text: displayName,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.sm + 4),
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
      cancelLabel: 'Cancel',
      confirmLabel: 'Confirm Payment',
      confirmColor: colors.actionPrimaryBg,
    );
    if (confirmed == true) {
      await _hostConfirm(participantId, 'confirm_paid');
    }
  }

  Future<bool?> _showActionDialog({
    required IconData icon,
    required Color iconBg,
    required Color iconBorder,
    required Color iconColor,
    required String title,
    required String cancelLabel,
    required String confirmLabel,
    required Color confirmColor,
    String? message,
    Widget? content,
  }) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return showSpliqoDialog<bool>(
      context: context,
      builder: (ctx) => SpliqoDialog(
        title: title,
        icon: icon,
        iconColor: iconColor,
        iconBgColor: iconBg,
        iconBorderColor: iconBorder,
        content:
            content ??
            Text(
              message ?? '',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
                height: 1.4,
              ),
            ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.textPrimary,
              side: BorderSide(color: colors.borderStrong),
            ),
            child: Text(cancelLabel, textAlign: TextAlign.center),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: confirmColor,
              foregroundColor: AppColors.white,
            ),
            child: Text(
              confirmLabel,
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  void _openShareSheet(
    SessionModel session,
    List<ParticipantModel> participants,
    List<SettlementModel> settlements,
    List<ClaimModel> claims,
  ) {
    unawaited(
      SettlementShareSheet.show(
        context,
        session: session,
        participants: participants,
        settlements: settlements,
        claims: claims,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(sessionRoomProvider(widget.sessionId));
    final colors = AppSemanticColors.of(context);

    if (state.isLoading && state.session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        body: const SpliqoLoadingState(label: 'Loading settlement…'),
      );
    }

    final session = state.session;
    if (session == null) {
      return Scaffold(
        backgroundColor: colors.canvas,
        appBar: const SpliqoTabHeader(
          title: 'Final Settlement',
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

    final isHost = state.isHost;
    _maybeCheckHostPayout(isHost);

    final canOverridePayer =
        isHost &&
        session.category.isSubscription &&
        !state.settlements.any((s) {
          final p = state.participants.cast<ParticipantModel?>().firstWhere(
            (item) => item?.id == s.participantId,
            orElse: () => null,
          );
          return p != null &&
              p.role != ParticipantRole.host &&
              (s.finalAmountPaise ?? 0) > 0 &&
              s.payStatus != PayStatus.unpaid;
        });

    return Scaffold(
      backgroundColor: colors.canvas,
      appBar: SpliqoTabHeader(
        title: 'Final Settlement',
        subtitle: session.cycleKey != null
            ? '${session.title} · ${session.cycleKey}'
            : session.title,
        trailing: canOverridePayer
            ? IconButton(
                tooltip: 'Override Payer',
                onPressed: () =>
                    unawaited(_showOverridePayerDialog(state, session)),
                style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
                icon: const Icon(Icons.swap_horiz_rounded),
              )
            : null,
      ),
      body: session.eventId != null
          ? _buildEventLedgerBannerView(context, colors, session)
          : (state.transfers.isNotEmpty
                ? _buildMultiPayerView(context, state, session)
                : (isHost
                      ? _buildHostView(context, state, session)
                      : _buildParticipantView(context, state, session))),
    );
  }

  Widget _buildEventLedgerBannerView(
    BuildContext context,
    AppSemanticColors colors,
    SessionModel session,
  ) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.all(AppSpacing.xl),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: AppRadius.roundedXl,
            border: Border.all(color: colors.berryBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: colors.berrySoftBg,
                  borderRadius: AppRadius.roundedLg,
                ),
                child: Icon(
                  Icons.celebration_rounded,
                  color: colors.berryFg,
                  size: 28,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                'Tracked in Event Ledger',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Total ${CurrencyFormatter.formatPaise(session.totalPaise)} is folded into your Event net balance so everyone settles in minimum UPI transfers instead of per-bill payments.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
              ElevatedButton.icon(
                onPressed: () {
                  final eid = session.eventId!;
                  final router = GoRouter.maybeOf(context);
                  if (router != null) {
                    unawaited(router.push(AppRoutes.eventDetailPath(eid)));
                  } else {
                    unawaited(
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => EventDetailScreen(eventId: eid),
                        ),
                      ),
                    );
                  }
                },
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: colors.actionBerryBg,
                  foregroundColor: AppColors.white,
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.roundedLg,
                  ),
                ),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: const Text(
                  'Open Event Ledger',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMultiPayerView(
    BuildContext context,
    SessionRoomState state,
    SessionModel session,
  ) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final currentUid = ref.read(authNotifierProvider).user?.id;
    final repo = ref.read(othersRepositoryProvider);

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.maxContentWidth),
        child: ListView(
          padding: const EdgeInsets.all(AppLayout.pageHorizontalPadding),
          children: [
            SubscriptionSectionCard(
              icon: Icons.account_balance_rounded,
              iconColor: colors.berryFg,
              title: 'Split Checkout Summary',
              trailing: SubscriptionStatusPill(
                label: 'Final',
                bg: colors.successSoftBg,
                fg: colors.successFg,
              ),
              child: Text(
                'Multiple people paid at checkout (${CurrencyFormatter.formatPaise(session.totalPaise)} total). Settle via these simplified transfers.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            SubscriptionSectionCard(
              icon: Icons.swap_horiz_rounded,
              iconColor: colors.warningFg,
              title: 'Simplified Transfers (${state.transfers.length})',
              child: Column(
                children: [
                  for (final tr in state.transfers) ...[
                    _buildSessionTransferCard(
                      context: context,
                      colors: colors,
                      tr: tr,
                      currentUid: currentUid,
                      isHost: state.isHost,
                      onPay: () async {
                        try {
                          final intent = await repo
                              .getSessionTransferPaymentIntent(
                                sessionId: session.id,
                                transferId: tr.id,
                              );
                          if (!mounted) {
                            return;
                          }
                          await UpiPaymentSheet.show(
                            context,
                            sessionId: tr.id,
                            mode: UpiPaymentSheetMode.payToHost,
                            amountPaise: tr.amountPaise,
                            referenceCode: intent.referenceCode,
                            payeeName: tr.toName,
                            intent: PaymentIntentModel(
                              payeeName: intent.payeeName,
                              payoutMethodType: PayoutMethodType.fromString(
                                intent.payoutMethodType,
                              ),
                              payoutMethodValue: intent.payoutMethodValue,
                              amountPaise: intent.amountPaise,
                              formattedAmount: intent.formattedAmount,
                              referenceCode: intent.referenceCode,
                            ),
                            onMarkPaid: () async {
                              await repo.markSessionTransferPaid(
                                sessionId: session.id,
                                transferId: tr.id,
                              );
                              await ref
                                  .read(
                                    sessionRoomProvider(session.id).notifier,
                                  )
                                  .refresh();
                            },
                          );
                        } on Object {
                          if (mounted) {
                            SpliqoToast.warning(
                              context,
                              'Could not load payee UPI details.',
                            );
                          }
                        }
                      },
                      onConfirm: () async {
                        await repo.confirmSessionTransfer(
                          sessionId: session.id,
                          transferId: tr.id,
                          action: 'confirm_paid',
                        );
                        await ref
                            .read(sessionRoomProvider(session.id).notifier)
                            .refresh();
                      },
                    ),
                    if (tr != state.transfers.last)
                      const SizedBox(height: AppSpacing.sm),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionTransferCard({
    required BuildContext context,
    required AppSemanticColors colors,
    required SessionTransferModel tr,
    required String? currentUid,
    required bool isHost,
    required VoidCallback onPay,
    required VoidCallback onConfirm,
  }) {
    final isDebtor = currentUid != null && tr.fromUserId == currentUid;
    final canConfirm = tr.toUserId != null
        ? (currentUid != null && tr.toUserId == currentUid)
        : isHost;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedMd,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${tr.fromName} → ${tr.toName}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                Text(
                  tr.payStatus == PayStatus.paid
                      ? 'Paid'
                      : (tr.payStatus == PayStatus.pending
                            ? 'Waiting for confirmation'
                            : 'Unpaid'),
                  style: TextStyle(
                    fontSize: 12,
                    color: tr.payStatus == PayStatus.paid
                        ? colors.successFg
                        : colors.warningFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          Text(
            CurrencyFormatter.formatPaise(tr.amountPaise),
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          const SizedBox(width: AppSpacing.sm),
          if (isDebtor && tr.payStatus == PayStatus.unpaid)
            ElevatedButton(
              onPressed: onPay,
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.actionBerryBg,
                foregroundColor: AppColors.white,
              ),
              child: const Text('Pay'),
            ),
          if (canConfirm && tr.payStatus != PayStatus.paid)
            ElevatedButton(
              onPressed: onConfirm,
              style: ElevatedButton.styleFrom(
                backgroundColor: colors.actionPrimaryBg,
                foregroundColor: AppColors.white,
              ),
              child: const Text('Confirm'),
            ),
        ],
      ),
    );
  }

  Future<void> _showOverridePayerDialog(
    SessionRoomState state,
    SessionModel session,
  ) async {
    final eligible = state.participants
        .where((p) => p.role != ParticipantRole.host && p.userId != null)
        .toList();
    if (eligible.isEmpty) {
      SpliqoToast.info(
        context,
        'No other Spliqo members available in this cycle.',
      );
      return;
    }
    final picked = await showModalBottomSheet<ParticipantModel>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.all(AppSpacing.md),
              child: Text(
                'Override Payer for This Cycle',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            for (final p in eligible)
              ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: Text(p.displayName),
                onTap: () => Navigator.of(sheetCtx).pop(p),
              ),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) {
      return;
    }
    try {
      await ref
          .read(subscriptionRepositoryProvider)
          .overrideCyclePayer(
            sessionId: session.id,
            newPayerParticipantId: picked.id,
          );
      if (!mounted) {
        return;
      }
      ref
        ..invalidate(sessionRoomProvider(widget.sessionId))
        ..invalidate(subscriptionsHubProvider);
      SpliqoToast.success(
        context,
        '${picked.displayName} is now the payer for this cycle.',
      );
    } on Object {
      if (mounted) {
        SpliqoToast.error(
          context,
          'Could not override payer. Make sure no payments have started.',
        );
      }
    }
  }

  Widget _buildHostView(
    BuildContext context,
    SessionRoomState state,
    SessionModel session,
  ) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final terms = SessionTerminology(
      session.category,
      billMetadata: session.billMetadata,
    );
    final payoutState = ref.watch(payoutProfileProvider);
    final missingPayout =
        payoutState.profile != null &&
        payoutState.profile!.upiIds.isEmpty &&
        (payoutState.profile!.phoneNumber?.trim().isEmpty ?? true);

    final totalParticipants = state.participants.length;
    var settledCount = 0;
    var payLaterCount = 0;
    var collectedPaise = 0;
    for (final p in state.participants) {
      final s = _settlementFor(state.settlements, p.id);
      final amount = s?.finalAmountPaise ?? 0;
      if (p.role == ParticipantRole.host || s?.payStatus == PayStatus.paid) {
        settledCount++;
        collectedPaise += amount;
      } else if (s?.payPreference == PayPreference.payLater) {
        payLaterCount++;
      }
    }
    final sortedParticipants = List<ParticipantModel>.from(state.participants)
      ..sort((a, b) {
        final rankA = _hostParticipantSortRank(
          a,
          _settlementFor(state.settlements, a.id),
        );
        final rankB = _hostParticipantSortRank(
          b,
          _settlementFor(state.settlements, b.id),
        );
        return rankA.compareTo(rankB);
      });
    final remainingPaise = session.totalPaise - collectedPaise;
    final allSettled =
        settledCount == totalParticipants && totalParticipants > 0;
    final progress = totalParticipants > 0
        ? settledCount / totalParticipants
        : 0.0;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.maxContentWidth),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppLayout.pageHorizontalPadding,
            AppSpacing.md,
            AppLayout.pageHorizontalPadding,
            AppSpacing.xl,
          ),
          children: [
            // Settlement Progress Hero Card
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: allSettled ? colors.successSoftBg : colors.surface,
                borderRadius: AppRadius.roundedLg,
                border: Border.all(
                  color: allSettled
                      ? colors.successBorder
                      : colors.primaryBorder,
                ),
                boxShadow: isDark ? null : AppShadows.softCard,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: allSettled
                              ? colors.surface
                              : colors.successSoftBg,
                          borderRadius: AppRadius.roundedMd,
                          border: Border.all(color: colors.successBorder),
                        ),
                        child: Icon(
                          allSettled
                              ? Icons.celebration_rounded
                              : Icons.verified_rounded,
                          color: colors.successFg,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm + 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              allSettled
                                  ? 'All Shares Settled'
                                  : terms.finalizedBannerTitle,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: allSettled
                                    ? colors.successFg
                                    : colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              payLaterCount > 0
                                  ? '$settledCount of $totalParticipants settled · $payLaterCount pay later · Total ${CurrencyFormatter.formatPaise(session.totalPaise)}'
                                  : '$settledCount of $totalParticipants settled · Total ${CurrencyFormatter.formatPaise(session.totalPaise)}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  SpliqoLinearProgress(
                    value: progress,
                    height: 7,
                    color: colors.successFg,
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  Row(
                    children: [
                      Expanded(
                        child: _MetricTile(
                          label: 'Collected',
                          amountPaise: collectedPaise,
                          bgColor: colors.successSoftBg,
                          fgColor: colors.successFg,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xs + 4),
                      Expanded(
                        child: _MetricTile(
                          label: 'Remaining',
                          amountPaise: remainingPaise < 0 ? 0 : remainingPaise,
                          bgColor: remainingPaise > 0
                              ? colors.warningSoftBg
                              : colors.surfaceVariant,
                          fgColor: remainingPaise > 0
                              ? colors.warningFg
                              : colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  if (allSettled) ...[
                    const SizedBox(height: AppSpacing.sm + 4),
                    OutlinedButton.icon(
                      onPressed: () => _openShareSheet(
                        session,
                        state.participants,
                        state.settlements,
                        state.claims,
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        foregroundColor: colors.successFg,
                        side: BorderSide(color: colors.successBorder),
                      ),
                      icon: const Icon(Icons.share_rounded, size: 17),
                      label: const Text('Export & Share Breakdown'),
                    ),
                  ],
                ],
              ),
            ),

            if (missingPayout) ...[
              const SizedBox(height: AppSpacing.md),
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: colors.warningSoftBg,
                  borderRadius: AppRadius.roundedLg,
                  border: Border.all(color: colors.warningBorder),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.account_balance_wallet_outlined,
                      color: colors.warningFg,
                      size: 20,
                    ),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Add your UPI ID in Profile',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.warningFg,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Participants need your UPI ID or mobile number to pay you directly.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.textPrimary,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: AppSpacing.sm),
                          FilledButton.tonalIcon(
                            onPressed: () {
                              final router = GoRouter.maybeOf(context);
                              if (router != null) {
                                unawaited(router.push(AppRoutes.profile));
                              }
                            },
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(48, 38),
                              backgroundColor: colors.surface,
                              foregroundColor: colors.warningFg,
                            ),
                            icon: const Icon(
                              Icons.person_outline_rounded,
                              size: 16,
                            ),
                            label: const Text('Open Profile'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: AppSpacing.lg),
            _SectionTitle(
              icon: Icons.groups_rounded,
              title: '${terms.personSingularTitle} Settlements & Actions',
              trailing: '$totalParticipants ${terms.peoplePlural}',
            ),
            const SizedBox(height: AppSpacing.sm),

            for (var i = 0; i < sortedParticipants.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.xs + 4),
              Builder(
                builder: (context) {
                  final participant = sortedParticipants[i];
                  final settlement = _settlementFor(
                    state.settlements,
                    participant.id,
                  );
                  final isSelf = participant.id == state.currentParticipantId;
                  return _HostParticipantCard(
                    participant: participant,
                    settlement: settlement,
                    isSelf: isSelf,
                    isAnyBusy: _isBusy,
                    rowBusyAction: _busyParticipantId == participant.id
                        ? _busyAction
                        : null,
                    category: session.category,
                    onTap: () => unawaited(
                      ParticipantItemsSheet.show(
                        context,
                        participant: participant,
                        isYou: isSelf,
                        session: session,
                        claims: state.claims,
                        isFinalized: true,
                        summaryTotalPaise: settlement?.finalAmountPaise,
                      ),
                    ),
                    onConfirmPaid: () => _showManualMarkPaidDialog(
                      participant.id,
                      participant.displayName,
                      settlement?.finalAmountPaise ?? 0,
                      payPreference: settlement?.payPreference,
                      isPendingConfirmation: true,
                      category: session.category,
                    ),
                    onReject: () => _showRejectDialog(
                      participant.id,
                      participant.displayName,
                    ),
                    onMarkOfflinePaid: () => _showManualMarkPaidDialog(
                      participant.id,
                      participant.displayName,
                      settlement?.finalAmountPaise ?? 0,
                      category: session.category,
                    ),
                  );
                },
              ),
            ],

            if (_errorMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              _ErrorBanner(message: _errorMessage!),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildParticipantView(
    BuildContext context,
    SessionRoomState state,
    SessionModel session,
  ) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final terms = SessionTerminology(
      session.category,
      billMetadata: session.billMetadata,
    );
    final currentParticipant = state.currentParticipant;
    final currentSettlement = state.currentSettlement;
    final myFinalAmountPaise = currentSettlement?.finalAmountPaise ?? 0;
    final payStatus = currentSettlement?.payStatus ?? PayStatus.unpaid;
    final payPref = currentSettlement?.payPreference ?? PayPreference.undecided;

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: AppLayout.maxContentWidth),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            AppLayout.pageHorizontalPadding,
            AppSpacing.md,
            AppLayout.pageHorizontalPadding,
            AppSpacing.xl,
          ),
          children: [
            // Bill Finalised Banner
            Container(
              padding: const EdgeInsets.all(AppSpacing.md),
              decoration: BoxDecoration(
                color: colors.successSoftBg,
                borderRadius: AppRadius.roundedLg,
                border: Border.all(color: colors.successBorder),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(color: colors.successBorder),
                    ),
                    child: Icon(
                      Icons.verified_rounded,
                      color: colors.successFg,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          terms.finalizedBannerTitle,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.successFg,
                          ),
                        ),
                        Text(
                          'Total ${CurrencyFormatter.formatPaise(session.totalPaise)} · Paid by ${state.hostDisplayName}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Your Final Share Card
            if (currentParticipant != null) ...[
              Container(
                padding: const EdgeInsets.all(AppSpacing.md + 4),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: AppRadius.roundedXl,
                  border: Border.all(
                    color: payStatus == PayStatus.paid
                        ? colors.successBorder
                        : payStatus == PayStatus.pending
                        ? colors.warningBorder
                        : colors.primaryBorder,
                    width: 1.3,
                  ),
                  boxShadow: isDark ? null : AppShadows.softCard,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'YOUR FINAL SHARE',
                          style: theme.textTheme.labelMedium?.copyWith(
                            letterSpacing: 0.7,
                            fontWeight: FontWeight.w800,
                            color: colors.textSecondary,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.successBadgeBg,
                            borderRadius: AppRadius.roundedFull,
                            border: Border.all(color: colors.successBorder),
                          ),
                          child: Text(
                            'Final',
                            style: TextStyle(
                              color: colors.successFg,
                              fontWeight: FontWeight.w800,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      CurrencyFormatter.formatPaise(myFinalAmountPaise),
                      style: theme.textTheme.headlineLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        color: colors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),

                    if (payStatus == PayStatus.paid) ...[
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: colors.successSoftBg,
                          borderRadius: AppRadius.roundedLg,
                          border: Border.all(color: colors.successBorder),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.check_circle_rounded,
                              color: colors.successFg,
                              size: 22,
                            ),
                            const SizedBox(width: AppSpacing.sm + 2),
                            Expanded(
                              child: Text(
                                'Payment confirmed by host!',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: colors.successFg,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ] else if (payStatus == PayStatus.pending) ...[
                      Container(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        decoration: BoxDecoration(
                          color: colors.warningSoftBg,
                          borderRadius: AppRadius.roundedLg,
                          border: Border.all(color: colors.warningBorder),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.hourglass_top_rounded,
                              color: colors.warningFg,
                              size: 22,
                            ),
                            const SizedBox(width: AppSpacing.sm + 2),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Waiting for host to confirm',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w800,
                                      color: colors.warningFg,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    payPref == PayPreference.payRestaurant
                                        ? 'You marked that you paid the ${terms.directPayeeDetailedLower} directly. Any pinned reminder clears automatically once ${state.hostDisplayName} confirms.'
                                        : 'You marked that you paid ${state.hostDisplayName}. Any pinned reminder clears automatically once confirmed.',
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
                      ),
                    ] else ...[
                      if (payPref == PayPreference.payLater) ...[
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: colors.tealSoftBg,
                            borderRadius: AppRadius.roundedLg,
                            border: Border.all(color: colors.tealBorder),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.schedule_rounded,
                                color: colors.tealFg,
                                size: 20,
                              ),
                              const SizedBox(width: AppSpacing.sm + 2),
                              Expanded(
                                child: Text(
                                  'Saved to pay ${state.hostDisplayName} later. You can settle anytime below.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.tealFg,
                                    fontWeight: FontWeight.w700,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: AppSpacing.md),
                      ],

                      // Primary Option 1: Pay to Host
                      ElevatedButton.icon(
                        onPressed: _isBusy
                            ? null
                            : () => _startPayToHost(state),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          backgroundColor: colors.actionPrimaryBg,
                          foregroundColor: AppColors.white,
                          disabledBackgroundColor: colors.actionDisabledBg,
                          disabledForegroundColor: colors.actionDisabledFg,
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedLg,
                          ),
                        ),
                        icon: _busyAction == _SettlementBusyAction.payToHost
                            ? SpliqoProgressIndicator.compact(
                                size: 18,
                                color: colors.actionDisabledFg,
                              )
                            : const Icon(
                                Icons.account_balance_wallet_rounded,
                                size: 20,
                              ),
                        label: Text(
                          _busyAction == _SettlementBusyAction.payToHost
                              ? 'Opening payment…'
                              : (payPref == PayPreference.payLater
                                    ? 'Pay Host Now'
                                    : 'Pay to Host'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),
                      // Primary Option 2: Pay Directly to Provider (Travel/Subscriptions) / Restaurant (Food)
                      const SizedBox(height: AppSpacing.sm + 2),
                      ElevatedButton.icon(
                        onPressed: _isBusy
                            ? null
                            : () => _startPayRestaurant(state),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(52),
                          backgroundColor: colors.actionInfoBg,
                          foregroundColor: AppColors.white,
                          disabledBackgroundColor: colors.actionDisabledBg,
                          disabledForegroundColor: colors.actionDisabledFg,
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedLg,
                          ),
                        ),
                        icon: _busyAction == _SettlementBusyAction.payDirect
                            ? SpliqoProgressIndicator.compact(
                                size: 18,
                                color: colors.actionDisabledFg,
                              )
                            : Icon(terms.directPayeeIcon, size: 20),
                        label: Text(
                          _busyAction == _SettlementBusyAction.payDirect
                              ? 'Preparing…'
                              : terms.payDirectButtonLabel,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                      ),

                      if (payPref != PayPreference.payLater) ...[
                        const SizedBox(height: AppSpacing.md),
                        Row(
                          children: [
                            Expanded(
                              child: Divider(height: 1, color: colors.border),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                              ),
                              child: Text(
                                'OR',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Divider(height: 1, color: colors.border),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        TextButton.icon(
                          onPressed: _isBusy
                              ? null
                              : () => _confirmPayLater(state.hostDisplayName),
                          style: TextButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                            foregroundColor: colors.textSecondary,
                          ),
                          icon: _busyAction == _SettlementBusyAction.payLater
                              ? SpliqoProgressIndicator.compact(
                                  size: 16,
                                  color: colors.textSecondary,
                                )
                              : const Icon(Icons.schedule_rounded, size: 18),
                          label: Text(
                            _busyAction == _SettlementBusyAction.payLater
                                ? 'Saving…'
                                : 'Pay to Host Later',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.lg),
            ],

            if (_errorMessage != null) ...[
              _ErrorBanner(message: _errorMessage!),
              const SizedBox(height: AppSpacing.md),
            ],

            // Privacy-safe Participants Section
            // SECURITY (STANDARDS.md §3.4): Guests never see other guests' amounts
            // or payment statuses; Host is explicitly badged Paid Restaurant/Provider.
            _SectionTitle(
              icon: Icons.groups_rounded,
              title: terms.peopleSectionTitle,
              trailing: '${state.participants.length} ${terms.peoplePlural}',
            ),
            const SizedBox(height: AppSpacing.sm),
            for (var i = 0; i < state.participants.length; i++) ...[
              if (i > 0) const SizedBox(height: AppSpacing.xs + 4),
              Builder(
                builder: (context) {
                  final participant = state.participants[i];
                  final isSelf = participant.id == currentParticipant?.id;
                  return _GuestParticipantRow(
                    participant: participant,
                    isSelf: isSelf,
                    category: session.category,
                    ownSettlement: isSelf ? currentSettlement : null,
                    onTap: () => unawaited(
                      ParticipantItemsSheet.show(
                        context,
                        participant: participant,
                        isYou: isSelf,
                        session: session,
                        claims: state.claims,
                        isFinalized: true,
                        summaryTotalPaise: isSelf
                            ? currentSettlement?.finalAmountPaise
                            : null,
                        // SECURITY (STANDARDS.md §3.4): Only owner/host see final share total.
                        showSummary: isSelf,
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }

  SettlementModel? _settlementFor(
    List<SettlementModel> settlements,
    String participantId,
  ) {
    return settlements.cast<SettlementModel?>().firstWhere(
      (item) => item?.participantId == participantId,
      orElse: () => null,
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const new({required this.icon, required this.title, this.trailing});

  final IconData icon;
  final String title;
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
            color: colors.primarySoftBg,
            borderRadius: AppRadius.roundedSm,
            border: Border.all(color: colors.primaryBorder),
          ),
          child: Icon(icon, size: 17, color: colors.primaryFg),
        ),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: colors.textPrimary,
            ),
          ),
        ),
        if (trailing != null)
          Text(
            trailing!,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.textMuted,
              fontWeight: FontWeight.w600,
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
        horizontal: AppSpacing.sm + 2,
        vertical: AppSpacing.xs + 6,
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
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            CurrencyFormatter.formatPaise(amountPaise),
            style: theme.textTheme.titleSmall?.copyWith(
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

class _HostParticipantCard extends StatelessWidget {
  const new({
    required this.participant,
    required this.settlement,
    required this.isSelf,
    required this.isAnyBusy,
    required this.rowBusyAction,
    required this.onTap,
    required this.onConfirmPaid,
    required this.onReject,
    required this.onMarkOfflinePaid,
    this.category = SessionCategory.food,
  });

  final ParticipantModel participant;
  final SettlementModel? settlement;
  final bool isSelf;
  final bool isAnyBusy;
  final _SettlementBusyAction? rowBusyAction;
  final SessionCategory category;
  final VoidCallback onTap;
  final VoidCallback onConfirmPaid;
  final VoidCallback onReject;
  final VoidCallback onMarkOfflinePaid;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isHostRow = participant.role == ParticipantRole.host;
    final payStatus = settlement?.payStatus ?? PayStatus.unpaid;
    final payPref = settlement?.payPreference ?? PayPreference.undecided;
    final isPending = !isHostRow && payStatus == PayStatus.pending;
    final isPaid = isHostRow || payStatus == PayStatus.paid;
    final amountPaise = settlement?.finalAmountPaise ?? 0;

    final terms = SessionTerminology(category);
    final directPaidLabel = terms.paidDirectBadge;
    final String methodLabel;
    if (isHostRow) {
      methodLabel = directPaidLabel;
    } else {
      switch (payPref) {
        case PayPreference.payToHost:
          methodLabel = 'Pay to Host';
        case PayPreference.payRestaurant:
          methodLabel = directPaidLabel;
        case PayPreference.payLater:
          methodLabel = 'Pay Later';
        case PayPreference.undecided:
          methodLabel = 'Undecided';
      }
    }

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedLg,
        side: BorderSide(
          color: isPending ? colors.warningBorder : colors.border,
          width: isPending ? 1.5 : 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: isPending
                ? const BorderRadius.vertical(
                    top: Radius.circular(AppRadius.lg),
                  )
                : AppRadius.roundedLg,
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                AppSpacing.sm + 4,
                AppSpacing.sm + 2,
                AppSpacing.xs + 4,
                isPending ? AppSpacing.xs + 2 : AppSpacing.sm + 2,
              ),
              child: Row(
                children: [
                  ParticipantAvatar(
                    seed: participant.avatarSeed,
                    displayName: participant.displayName,
                    isHost: isHostRow,
                    radius: 17,
                  ),
                  const SizedBox(width: AppSpacing.sm + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: AppSpacing.xs,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              participant.displayName +
                                  (isSelf ? ' (You)' : ''),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                              ),
                            ),
                            if (isHostRow)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.warningBadgeBg,
                                  borderRadius: AppRadius.roundedSm,
                                ),
                                child: Text(
                                  'Host',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: colors.warningFg,
                                  ),
                                ),
                              ),
                            if (participant.isPlaceholder)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.infoSoftBg,
                                  borderRadius: AppRadius.roundedSm,
                                  border: Border.all(color: colors.infoBorder),
                                ),
                                child: Text(
                                  'Contact · Not on Spliqo',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: colors.infoFg,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Wrap(
                          spacing: 6,
                          runSpacing: 3,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              methodLabel,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 11,
                                color: colors.textSecondary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            _StatusBadge(
                              label: isPaid
                                  ? (isHostRow ? directPaidLabel : 'Paid')
                                  : isPending
                                  ? 'Pending Confirmation'
                                  : payPref == PayPreference.payLater
                                  ? 'Pay Later'
                                  : 'Unpaid',
                              bgColor: isPaid
                                  ? colors.successSoftBg
                                  : isPending
                                  ? colors.warningSoftBg
                                  : payPref == PayPreference.payLater
                                  ? colors.tealSoftBg
                                  : colors.errorSoftBg,
                              fgColor: isPaid
                                  ? colors.successFg
                                  : isPending
                                  ? colors.warningFg
                                  : payPref == PayPreference.payLater
                                  ? colors.tealFg
                                  : colors.errorFg,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs + 2),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        CurrencyFormatter.formatPaise(amountPaise),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (!isHostRow && !isPaid && !isPending) ...[
                        const SizedBox(height: 6),
                        FilledButton.tonalIcon(
                          onPressed: isAnyBusy ? null : onMarkOfflinePaid,
                          style: FilledButton.styleFrom(
                            backgroundColor: colors.primarySoftBg,
                            foregroundColor: colors.primaryFg,
                            disabledBackgroundColor: colors.actionDisabledBg,
                            disabledForegroundColor: colors.actionDisabledFg,
                            minimumSize: const Size(0, 40),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: AppRadius.roundedSm,
                              side: BorderSide(
                                color: isAnyBusy
                                    ? colors.border
                                    : colors.primaryBorder,
                              ),
                            ),
                          ),
                          icon:
                              rowBusyAction == _SettlementBusyAction.hostConfirm
                              ? SpliqoProgressIndicator.compact(
                                  size: 13,
                                  color: colors.actionDisabledFg,
                                )
                              : const Icon(
                                  Icons.check_circle_outline_rounded,
                                  size: 14,
                                ),
                          label: Text(
                            rowBusyAction == _SettlementBusyAction.hostConfirm
                                ? 'Saving…'
                                : 'Mark Paid',
                            style: const TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 17,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
          if (isPending && payPref == PayPreference.payRestaurant)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm + 4,
                0,
                AppSpacing.sm + 4,
                AppSpacing.xs + 2,
              ),
              child: Text(
                'Claimed direct ${terms.directPayeeDetailedLower} payment',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.infoFg,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          if (isPending)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm + 4,
                AppSpacing.xxs,
                AppSpacing.sm + 4,
                AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: isAnyBusy ? null : onReject,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        foregroundColor: colors.errorFg,
                        side: BorderSide(color: colors.errorBorder),
                      ),
                      icon: rowBusyAction == _SettlementBusyAction.hostReject
                          ? SpliqoProgressIndicator.compact(
                              size: 16,
                              color: colors.actionDisabledFg,
                            )
                          : const Icon(Icons.close_rounded, size: 16),
                      label: Text(
                        rowBusyAction == _SettlementBusyAction.hostReject
                            ? 'Rejecting…'
                            : 'Reject',
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: isAnyBusy ? null : onConfirmPaid,
                      style: ElevatedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        backgroundColor: colors.actionPrimaryBg,
                        foregroundColor: AppColors.white,
                        disabledBackgroundColor: colors.actionDisabledBg,
                        disabledForegroundColor: colors.actionDisabledFg,
                      ),
                      icon: rowBusyAction == _SettlementBusyAction.hostConfirm
                          ? SpliqoProgressIndicator.compact(
                              size: 16,
                              color: colors.actionDisabledFg,
                            )
                          : const Icon(Icons.check_rounded, size: 16),
                      label: Text(
                        rowBusyAction == _SettlementBusyAction.hostConfirm
                            ? 'Confirming…'
                            : 'Confirm Paid',
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _GuestParticipantRow extends StatelessWidget {
  const new({
    required this.participant,
    required this.isSelf,
    required this.onTap,
    this.ownSettlement,
    this.category = SessionCategory.food,
  });

  final ParticipantModel participant;
  final bool isSelf;
  final VoidCallback onTap;
  final SettlementModel? ownSettlement;
  final SessionCategory category;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isHostRow = participant.role == ParticipantRole.host;

    final terms = SessionTerminology(category);
    Widget? trailingBadge;
    if (isHostRow) {
      trailingBadge = _StatusBadge(
        label: terms.paidDirectBadge,
        bgColor: colors.successSoftBg,
        fgColor: colors.successFg,
      );
    } else if (isSelf && ownSettlement != null) {
      final s = ownSettlement!;
      final label = s.payStatus == PayStatus.paid
          ? 'Paid'
          : s.payStatus == PayStatus.pending
          ? 'Pending'
          : s.payPreference == PayPreference.payLater
          ? 'Pay Later'
          : 'Unpaid';
      final bg = s.payStatus == PayStatus.paid
          ? colors.successSoftBg
          : s.payStatus == PayStatus.pending
          ? colors.warningSoftBg
          : s.payPreference == PayPreference.payLater
          ? colors.tealSoftBg
          : colors.errorSoftBg;
      final fg = s.payStatus == PayStatus.paid
          ? colors.successFg
          : s.payStatus == PayStatus.pending
          ? colors.warningFg
          : s.payPreference == PayPreference.payLater
          ? colors.tealFg
          : colors.errorFg;
      trailingBadge = _StatusBadge(label: label, bgColor: bg, fgColor: fg);
    }

    return Semantics(
      button: true,
      label:
          'View ${terms.itemPlural} ${terms.claimVerbPast} ${terms.isFood ? "by" : "to"} ${participant.displayName}',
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
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md - 2,
              AppSpacing.sm + 4,
              AppSpacing.sm + 2,
              AppSpacing.sm + 4,
            ),
            child: Row(
              children: [
                ParticipantAvatar(
                  seed: participant.avatarSeed,
                  displayName: participant.displayName,
                  isHost: isHostRow,
                  radius: 19,
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        participant.displayName + (isSelf ? ' (You)' : ''),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        isHostRow ? 'Host' : terms.personSingularTitle,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textMuted,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                ?trailingBadge,
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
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

class _StatusBadge extends StatelessWidget {
  const new({
    required this.label,
    required this.bgColor,
    required this.fgColor,
  });

  final String label;
  final Color bgColor;
  final Color fgColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: AppRadius.roundedFull,
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
          color: fgColor,
        ),
      ),
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const new({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: colors.errorSoftBg,
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.errorBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, color: colors.errorFg, size: 18),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                color: colors.errorFg,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
