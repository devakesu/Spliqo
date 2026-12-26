import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/logging/app_logger.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';

/// Confirmation bottom sheet shown when an invited participant taps an
/// unaccepted split in Home's Active Splits section.
///
/// Displays the trip/split summary, host name, assigned ticket(s) (loaded live
/// when available), and Estimated/Final share before asking to accept.
class TravelInviteAcceptSheet extends ConsumerStatefulWidget {
  const new({
    required this.summary,
    required this.onAccept,
    this.loadDetails = true,
    super.key,
  });

  final ActiveSessionSummary summary;
  final Future<void> Function() onAccept;

  /// When false (e.g., widget tests), displays `summary.myAssignedItemNames`
  /// directly without issuing extra Supabase reads.
  final bool loadDetails;

  /// Presents the modal confirmation sheet and returns `true` if accepted.
  static Future<bool> show(
    BuildContext context, {
    required ActiveSessionSummary summary,
    required Future<void> Function() onAccept,
    bool loadDetails = true,
  }) async {
    final colors = AppSemanticColors.of(context);
    final accepted = await showModalBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (_) => TravelInviteAcceptSheet(
        summary: summary,
        onAccept: onAccept,
        loadDetails: loadDetails,
      ),
    );
    return accepted == true;
  }

  @override
  ConsumerState<TravelInviteAcceptSheet> createState() =>
      _TravelInviteAcceptSheetState();
}

class _TravelInviteAcceptSheetState
    extends ConsumerState<TravelInviteAcceptSheet> {
  bool _isLoadingDetails = false;
  bool _isAccepting = false;
  String? _hostName;
  List<BillItemModel> _assignedTickets = const <BillItemModel>[];
  Map<String, int> _itemSharePaiseById = const <String, int>{};
  int? _estimatedTotalSharePaise;

  SessionTerminology get _terms => SessionTerminology(
    widget.summary.session.category,
    billMetadata: widget.summary.session.billMetadata,
  );
  bool get _isTravel => _terms.isTravel;
  bool get _isRide => _terms.isRide;
  bool get _isFinalized => widget.summary.isFinalized;

  String get _transitLabel => _terms.inviteSubLabel;

  @override
  void initState() {
    super.initState();
    _hostName = widget.summary.hostDisplayName;
    if (widget.loadDetails) {
      unawaited(_fetchAssignedTicketDetails());
    }
  }

  Future<void> _fetchAssignedTicketDetails() async {
    setState(() => _isLoadingDetails = true);
    try {
      final repo = ref.read(sessionRepositoryProvider);
      final sid = widget.summary.session.id;
      final results = await Future.wait<Object>([
        repo.fetchSession(sid),
        repo.fetchParticipants(sid),
        repo.fetchClaims(sid),
      ]);
      if (!mounted) {
        return;
      }
      final fullSession = results[0] as SessionModel;
      final participants = results[1] as List<ParticipantModel>;
      final claims = results[2] as List<ClaimModel>;

      final host = participants.cast<ParticipantModel?>().firstWhere(
        (p) => p?.role == ParticipantRole.host,
        orElse: () => null,
      );
      final myUserId = ref.read(authNotifierProvider).user?.id;
      final mine = myUserId == null
          ? null
          : participants.cast<ParticipantModel?>().firstWhere(
              (p) => p?.userId == myUserId,
              orElse: () => null,
            );
      final myPid = mine?.id;
      final assignedIds = myPid == null
          ? <String>{}
          : claims
                .where((c) => c.participantId == myPid)
                .map((c) => c.itemId)
                .toSet();
      final tickets = fullSession.items
          .where((item) => !item.isSharedFee && assignedIds.contains(item.id))
          .toList();

      // MONEY: Compute caller's divided share per item via splitExact so shared
      // routes/tickets never display full lump-sum prices as the guest's share.
      final shareByItem = <String, int>{};
      var itemsSubtotalShare = 0;
      if (myPid != null) {
        for (final item in fullSession.items) {
          if (!assignedIds.contains(item.id)) {
            continue;
          }
          final claimantIds = claims
              .where((c) => c.itemId == item.id)
              .map((c) => c.participantId)
              .toSet();
          if (claimantIds.isEmpty || !claimantIds.contains(myPid)) {
            continue;
          }
          final share =
              splitExact(item.pricePaise, {
                for (final id in claimantIds) id: 1,
              })[myPid] ??
              0;
          itemsSubtotalShare += share;
          if (!item.isSharedFee) {
            shareByItem[item.id] = share;
          }
        }
      }
      final estTotal = itemsSubtotalShare > 0 && fullSession.subtotalPaise > 0
          ? estimateSharePaise(
              itemsPaise: itemsSubtotalShare,
              subtotalPaise: fullSession.subtotalPaise,
              totalPaise: fullSession.totalPaise,
            )
          : null;

      setState(() {
        _hostName = host?.displayName ?? _hostName;
        _assignedTickets = tickets;
        _itemSharePaiseById = shareByItem;
        _estimatedTotalSharePaise = estTotal;
        _isLoadingDetails = false;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() => _isLoadingDetails = false);
    }
  }

  Future<void> _handleAccept() async {
    if (_isAccepting) {
      return;
    }
    unawaited(HapticFeedbackService.impact());
    setState(() => _isAccepting = true);
    try {
      await widget.onAccept();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Failure catch (f) {
      if (!mounted) {
        return;
      }
      setState(() => _isAccepting = false);
      SpliqoToast.error(context, f.message);
    } on Object catch (e, st) {
      AppLogger.recordError(e, st, context: 'travel_invite_accept');
      if (!mounted) {
        return;
      }
      setState(() => _isAccepting = false);
      SpliqoToast.error(
        context,
        'Could not accept invitation. Please try again.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final session = widget.summary.session;
    final hostDisplay = (_hostName != null && _hostName!.trim().isNotEmpty)
        ? _hostName!.trim()
        : 'Host';
    final fallbackNames = widget.summary.myAssignedItemNames;
    final hasAssigned = _assignedTickets.isNotEmpty || fallbackNames.isNotEmpty;
    final estimatedSumPaise =
        _estimatedTotalSharePaise ??
        _assignedTickets.fold<int>(
          0,
          (sum, item) =>
              sum + (_itemSharePaiseById[item.id] ?? item.pricePaise),
        );
    final maxHeight = MediaQuery.sizeOf(context).height * 0.82;

    final accentFg = _isTravel ? colors.infoFg : colors.primaryFg;
    final accentSoftBg = _isTravel ? colors.infoSoftBg : colors.primarySoftBg;
    final accentBorder = _isTravel ? colors.infoBorder : colors.primaryBorder;

    return PopScope(
      canPop: !_isAccepting,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Grab handle
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  margin: const EdgeInsets.only(top: AppSpacing.sm + 2),
                  decoration: BoxDecoration(
                    color: colors.dragHandle,
                    borderRadius: AppRadius.roundedFull,
                  ),
                ),
              ),
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.sm,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: accentSoftBg,
                        borderRadius: AppRadius.roundedMd,
                        border: Border.all(color: accentBorder),
                      ),
                      child: Icon(
                        _terms.categoryIcon,
                        color: accentFg,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 4),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _isRide
                                ? 'Ride Split Invitation'
                                : (_isTravel
                                      ? AppStrings.travelInviteSheetTitle
                                      : 'Split Invitation'),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.warningSoftBg,
                              borderRadius: AppRadius.roundedFull,
                            ),
                            child: Text(
                              AppStrings.activeSplitNotAcceptedPill,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.warningFg,
                                fontWeight: FontWeight.w800,
                                fontSize: 10.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: _isAccepting
                          ? null
                          : () => Navigator.of(context).pop(false),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        foregroundColor: colors.textMuted,
                      ),
                      icon: const Icon(Icons.close_rounded, size: 22),
                    ),
                  ],
                ),
              ),

              // Flat tinted trip summary strip (no nested boxes)
              Container(
                color: colors.surfaceVariant.withAlpha(110),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.lg,
                  vertical: AppSpacing.sm + 6,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            session.title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: colors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Wrap(
                            spacing: AppSpacing.sm,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Hosted by $hostDisplay',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.xs + 4,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: accentSoftBg,
                                  borderRadius: AppRadius.roundedFull,
                                ),
                                child: Text(
                                  _transitLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: accentFg,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 10.5,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          'Total',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.textMuted,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          CurrencyFormatter.formatPaise(session.totalPaise),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: colors.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.border),

              // Scrollable assignment details
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    AppSpacing.lg,
                    AppSpacing.md,
                    AppSpacing.lg,
                    AppSpacing.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _isRide
                            ? 'Your Assigned Route'
                            : (_isTravel
                                  ? 'Your Assigned Ticket'
                                  : 'Your Items'),
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      if (_isLoadingDetails && !hasAssigned)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.md,
                          ),
                          child: Row(
                            children: [
                              SpliqoProgressIndicator.compact(
                                size: 18,
                                color: accentFg,
                              ),
                              const SizedBox(width: AppSpacing.sm + 2),
                              Text(
                                _isRide
                                    ? 'Loading route details…'
                                    : 'Loading ticket details…',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (_assignedTickets.isNotEmpty)
                        for (var i = 0; i < _assignedTickets.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: colors.border),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.sm + 2,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _terms.itemIcon,
                                  size: 18,
                                  color: accentFg,
                                ),
                                const SizedBox(width: AppSpacing.sm + 2),
                                Expanded(
                                  child: Text(
                                    _assignedTickets[i].name,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ),
                                Text(
                                  CurrencyFormatter.formatPaise(
                                    _itemSharePaiseById[_assignedTickets[i]
                                            .id] ??
                                        _assignedTickets[i].pricePaise,
                                  ),
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: colors.textPrimary,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ]
                      else if (fallbackNames.isNotEmpty)
                        for (var i = 0; i < fallbackNames.length; i++) ...[
                          if (i > 0) Divider(height: 1, color: colors.border),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.sm + 2,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _terms.itemIcon,
                                  size: 18,
                                  color: accentFg,
                                ),
                                const SizedBox(width: AppSpacing.sm + 2),
                                Expanded(
                                  child: Text(
                                    fallbackNames[i],
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ]
                      else
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: accentSoftBg,
                            borderRadius: AppRadius.roundedMd,
                            border: Border.all(color: accentBorder),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 18,
                                color: accentFg,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Expanded(
                                child: Text(
                                  _isRide
                                      ? 'No route assigned yet — accept to ride full distance or select your stops.'
                                      : (_isTravel
                                            ? 'No ticket assigned yet — accept to pick your ticket or wait for the host.'
                                            : 'Accept to join the room and select your items.'),
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.textPrimary,
                                    height: 1.35,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                      // Share summary (strictly labelled Final vs Estimated)
                      if (_isFinalized &&
                          widget.summary.myFinalAmountPaise != null) ...[
                        const SizedBox(height: AppSpacing.md),
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: colors.successSoftBg,
                            borderRadius: AppRadius.roundedMd,
                            border: Border.all(color: colors.successBorder),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Your share',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: colors.successFg,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      CurrencyFormatter.formatPaise(
                                        widget.summary.myFinalAmountPaise!,
                                      ),
                                      style: theme.textTheme.headlineSmall
                                          ?.copyWith(
                                            color: colors.successFg,
                                            fontWeight: FontWeight.w900,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm + 2,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: AppRadius.roundedFull,
                                  border: Border.all(
                                    color: colors.successBorder,
                                  ),
                                ),
                                child: Text(
                                  AppStrings.finalTag,
                                  style: TextStyle(
                                    color: colors.successFg,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ] else if (estimatedSumPaise > 0) ...[
                        const SizedBox(height: AppSpacing.md),
                        Container(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          decoration: BoxDecoration(
                            color: accentSoftBg,
                            borderRadius: AppRadius.roundedMd,
                            border: Border.all(color: accentBorder),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _isRide
                                          ? 'Estimated route share'
                                          : (_isTravel
                                                ? 'Assigned fare (before fees)'
                                                : 'Assigned items (before tax)'),
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: accentFg,
                                            fontWeight: FontWeight.w700,
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      CurrencyFormatter.formatPaise(
                                        estimatedSumPaise,
                                      ),
                                      style: theme.textTheme.titleLarge
                                          ?.copyWith(
                                            color: colors.textPrimary,
                                            fontWeight: FontWeight.w900,
                                            fontFeatures: const [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm + 2,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surface,
                                  borderRadius: AppRadius.roundedFull,
                                  border: Border.all(color: accentBorder),
                                ),
                                child: Text(
                                  AppStrings.estimatedTag,
                                  style: TextStyle(
                                    color: accentFg,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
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
              ),

              Divider(height: 1, color: colors.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.md,
                  AppSpacing.lg,
                  AppSpacing.sm + 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FilledButton.icon(
                      onPressed: _isAccepting ? null : _handleAccept,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(50),
                        backgroundColor: AppColors.brandPrimary,
                        foregroundColor: AppColors.white,
                        shape: const RoundedRectangleBorder(
                          borderRadius: AppRadius.roundedLg,
                        ),
                      ),
                      icon: _isAccepting
                          ? const SpliqoProgressIndicator.compact(
                              size: 18,
                              color: AppColors.white,
                            )
                          : const Icon(Icons.check_circle_rounded, size: 20),
                      label: Text(
                        _isFinalized
                            ? 'Accept & View Payment'
                            : 'Accept & Continue',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    TextButton(
                      onPressed: _isAccepting
                          ? null
                          : () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        foregroundColor: colors.textSecondary,
                      ),
                      child: const Text(
                        'Not Now',
                        style: TextStyle(fontWeight: FontWeight.w700),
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
