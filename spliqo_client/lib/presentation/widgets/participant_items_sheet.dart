import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';

/// Shared modal bottom sheet showing all items claimed by (or assigned to) a
/// participant, reused across both HostReviewScreen (Estimated) and
/// SettlementScreen (Final).
class ParticipantItemsSheet extends StatefulWidget {
  const new({
    required this.participant,
    required this.isYou,
    required this.items,
    required this.itemsSubtotalPaise,
    required this.isFinalized,
    this.summaryTotalPaise,
    this.showSummary = true,
    this.isTravel = false,
    this.isRide = false,
    this.category,
    super.key,
  });

  final ParticipantModel participant;
  final bool isYou;
  final List<ClaimedItemBreakdown> items;
  final int itemsSubtotalPaise;
  final bool isFinalized;
  final int? summaryTotalPaise;
  final bool showSummary;
  final bool isTravel;
  final bool isRide;
  final SessionCategory? category;

  /// Computes itemized integer-paise shares using `splitExact` and presents the sheet.
  static Future<void> show(
    BuildContext context, {
    required ParticipantModel participant,
    required bool isYou,
    required SessionModel session,
    required List<ClaimModel> claims,
    required bool isFinalized,
    int? summaryTotalPaise,
    bool showSummary = true,
  }) {
    final breakdown = <ClaimedItemBreakdown>[];
    for (final item in session.items) {
      final itemClaims = claims.where((c) => c.itemId == item.id).toList();
      final ownClaim = itemClaims.cast<ClaimModel?>().firstWhere(
        (c) => c?.participantId == participant.id,
        orElse: () => null,
      );
      if (ownClaim == null) {
        continue;
      }
      final claimantIds = itemClaims.map((c) => c.participantId).toSet();
      final shares = splitExact(item.pricePaise, {
        for (final id in claimantIds) id: 1,
      });
      final equalShare = shares[participant.id] ?? 0;
      final isSubSingleItem =
          session.category.isSubscription && session.items.length == 1;
      final useAuthoritativeShare =
          isSubSingleItem && showSummary && summaryTotalPaise != null;
      final effectiveShare = useAuthoritativeShare
          ? summaryTotalPaise
          : equalShare;
      final isWeighted =
          useAuthoritativeShare && summaryTotalPaise != equalShare;
      breakdown.add(
        ClaimedItemBreakdown(
          item: item,
          sharePaise: effectiveShare,
          sharedCount: claimantIds.length,
          isHostAssigned: ownClaim.source == ClaimSource.hostAssigned,
          isWeightedShare: isWeighted,
          hideGuessedAmount: isSubSingleItem && !showSummary,
        ),
      );
    }

    final itemsSubtotalPaise = breakdown.fold<int>(
      0,
      (sum, entry) => sum + entry.sharePaise,
    );

    final isTravel = session.category.isTravel;
    final isRide = session.category.isRide;
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ParticipantItemsSheet(
        participant: participant,
        isYou: isYou,
        items: breakdown,
        itemsSubtotalPaise: itemsSubtotalPaise,
        isFinalized: isFinalized,
        summaryTotalPaise: summaryTotalPaise,
        showSummary: showSummary,
        isTravel: isTravel,
        isRide: isRide,
        category: session.category,
      ),
    );
  }

  @override
  State<ParticipantItemsSheet> createState() => _ParticipantItemsSheetState();
}

class _ParticipantItemsSheetState extends State<ParticipantItemsSheet> {
  final ScrollController _scrollController = ScrollController();
  bool _isScrollable = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrollable());
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _updateScrollable([ScrollMetrics? metrics]) {
    if (!mounted) {
      return;
    }
    final maxExtent =
        metrics?.maxScrollExtent ??
        (_scrollController.hasClients
            ? _scrollController.position.maxScrollExtent
            : 0.0);
    final canScroll = maxExtent > 1.0;
    if (canScroll != _isScrollable) {
      setState(() => _isScrollable = canScroll);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final participant = widget.participant;
    final items = widget.items;
    final isYou = widget.isYou;
    final isFinalized = widget.isFinalized;
    final showSummary = widget.showSummary;
    final itemsSubtotalPaise = widget.itemsSubtotalPaise;
    final isHost = participant.role == ParticipantRole.host;
    final totalPaise = widget.summaryTotalPaise ?? itemsSubtotalPaise;
    final adjustmentsPaise = totalPaise - itemsSubtotalPaise;
    final terms = widget.category != null
        ? SessionTerminology(widget.category!)
        : SessionTerminology.fromBooleans(
            isTravel: widget.isTravel,
            isRide: widget.isRide,
          );
    final countableCount = terms.isTravel
        ? items.where((e) => !e.item.isSharedFee).length
        : items.length;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.xl),
        ),
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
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
                const SizedBox(height: AppSpacing.md),

                // Header
                Row(
                  children: [
                    ParticipantAvatar(
                      seed: participant.avatarSeed,
                      displayName: participant.displayName,
                      isHost: isHost,
                      radius: 22,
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
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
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
                            '${terms.itemCountLabel(countableCount)} ${terms.claimVerbPast}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: 'Close',
                      icon: Icon(
                        Icons.close_rounded,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.md),

                // Items list or empty state
                if (items.isEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.xl,
                    ),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: AppRadius.roundedLg,
                      border: Border.all(color: colors.border),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          terms.emptyItemIcon,
                          size: 32,
                          color: colors.textMuted,
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Text(
                          'No ${terms.itemPlural} ${terms.claimVerbPast} yet',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          terms.isRide
                              ? 'Route segments claimed by or assigned to this rider will appear here.'
                              : (terms.isTravel
                                    ? 'Tickets claimed by or assigned to this traveller will appear here.'
                                    : 'Items claimed by or assigned to this participant will appear here.'),
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Flexible(
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: (notification) {
                        final maxExtent = notification.metrics.maxScrollExtent;
                        if ((maxExtent > 1.0) != _isScrollable) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _updateScrollable(notification.metrics);
                          });
                        }
                        return false;
                      },
                      child: RawScrollbar(
                        controller: _scrollController,
                        thumbVisibility: _isScrollable,
                        trackVisibility: false,
                        thickness: 4,
                        radius: const Radius.circular(AppRadius.full),
                        minThumbLength: 36,
                        crossAxisMargin: 1,
                        thumbColor: colors.borderStrong.withValues(alpha: 0.7),
                        child: ListView.separated(
                          controller: _scrollController,
                          shrinkWrap: true,
                          padding: EdgeInsets.only(
                            right: _isScrollable ? AppSpacing.sm + 4 : 0,
                          ),
                          itemCount: items.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: AppSpacing.xs + 4),
                          itemBuilder: (context, index) {
                            final entry = items[index];
                            final isShared = entry.sharedCount > 1;
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.md - 2,
                                vertical: AppSpacing.sm + 4,
                              ),
                              decoration: BoxDecoration(
                                color: colors.surfaceVariant,
                                borderRadius: AppRadius.roundedLg,
                                border: Border.all(color: colors.border),
                              ),
                              child: Row(
                                children: [
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: isShared
                                          ? colors.infoSoftBg
                                          : colors.tealSoftBg,
                                      borderRadius: AppRadius.roundedSm,
                                      border: Border.all(
                                        color: isShared
                                            ? colors.infoBorder
                                            : colors.tealBorder,
                                      ),
                                    ),
                                    child: Icon(
                                      isShared
                                          ? Icons.call_split_rounded
                                          : Icons.straight_rounded,
                                      size: 18,
                                      color: isShared
                                          ? colors.infoFg
                                          : colors.tealFg,
                                    ),
                                  ),
                                  const SizedBox(width: AppSpacing.sm + 4),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          entry.item.name,
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                                color: colors.textPrimary,
                                              ),
                                        ),
                                        const SizedBox(height: 4),
                                        Wrap(
                                          spacing: AppSpacing.xs + 2,
                                          runSpacing: 4,
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: isShared
                                                    ? colors.infoSoftBg
                                                    : colors.tealSoftBg,
                                                borderRadius:
                                                    AppRadius.roundedFull,
                                              ),
                                              child: Text(
                                                entry.isWeightedShare
                                                    ? 'Weighted split'
                                                    : (isShared
                                                          ? 'Shared by ${entry.sharedCount}'
                                                          : 'Solo'),
                                                style: TextStyle(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: isShared
                                                      ? colors.infoFg
                                                      : colors.tealFg,
                                                ),
                                              ),
                                            ),
                                            if (entry.isHostAssigned)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: colors.warningBadgeBg,
                                                  borderRadius:
                                                      AppRadius.roundedFull,
                                                ),
                                                child: Text(
                                                  'Host assigned',
                                                  style: TextStyle(
                                                    fontSize: 10.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: colors.warningFg,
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
                                      if (!entry.hideGuessedAmount)
                                        Text(
                                          CurrencyFormatter.formatPaise(
                                            entry.sharePaise,
                                          ),
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                                color: colors.textPrimary,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        )
                                      else
                                        Text(
                                          'Private share',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: colors.textMuted,
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                      if (isShared)
                                        Text(
                                          'of ${CurrencyFormatter.formatPaise(entry.item.pricePaise)}',
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: colors.textMuted,
                                                fontSize: 10.5,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),

                if (showSummary) ...[
                  const SizedBox(height: AppSpacing.md),

                  // Summary card: Estimated before finalisation, Final after.
                  Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: colors.primarySoftBg,
                      borderRadius: AppRadius.roundedLg,
                      border: Border.all(color: colors.primaryBorder),
                    ),
                    child: Column(
                      children: [
                        _SummaryLine(
                          label: terms.subtotalSummaryLabel,
                          amountPaise: itemsSubtotalPaise,
                        ),
                        if (!terms.category.isSubscription ||
                            adjustmentsPaise != 0) ...[
                          const SizedBox(height: 6),
                          _SummaryLine(
                            label: isFinalized
                                ? 'Tax, Adj. & Rounding'
                                : 'Est. Tax & Adj.',
                            amountPaise: adjustmentsPaise,
                          ),
                        ],
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: AppSpacing.sm,
                          ),
                          child: Divider(
                            height: 1,
                            color: colors.primaryBorder,
                          ),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                isFinalized ? 'Final Share' : 'Estimated Share',
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: colors.textPrimary,
                                ),
                              ),
                            ),
                            Text(
                              CurrencyFormatter.formatPaise(totalPaise),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.primaryFg,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Breakdown entry for a single claimed bill item.
class ClaimedItemBreakdown {
  const new({
    required this.item,
    required this.sharePaise,
    required this.sharedCount,
    required this.isHostAssigned,
    this.isWeightedShare = false,
    this.hideGuessedAmount = false,
  });

  final BillItemModel item;
  final int sharePaise;
  final int sharedCount;
  final bool isHostAssigned;
  final bool isWeightedShare;
  final bool hideGuessedAmount;
}

class _SummaryLine extends StatelessWidget {
  const new({required this.label, required this.amountPaise});

  final String label;
  final int amountPaise;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Text(
          CurrencyFormatter.formatPaise(amountPaise),
          style: theme.textTheme.bodySmall?.copyWith(
            color: colors.textPrimary,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}
