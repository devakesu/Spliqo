import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/activity_models.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/home_split_cards.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';

/// Top finalized-only Balance Strip (`You Owe` and `To Collect`).
///
/// MONEY: Displays ONLY server-finalized obligations (`participant_settlements`
/// and `session_transfers`). Live estimates are never summed here.
class ActivityBalanceStrip extends StatelessWidget {
  const new({
    required this.balances,
    required this.onTapYouOwe,
    required this.onTapToCollect,
    super.key,
  });

  final ActivityBalanceSummary balances;
  final VoidCallback onTapYouOwe;
  final VoidCallback onTapToCollect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final oweParts = <String>[];
    if (balances.youOweCount > 0) {
      oweParts.add('${balances.youOweCount} unpaid');
    }
    if (balances.payLaterCount > 0) {
      oweParts.add('${balances.payLaterCount} Pay Later');
    }
    if (balances.awaitingConfirmationOutgoingCount > 0) {
      oweParts.add(
        '${balances.awaitingConfirmationOutgoingCount} awaiting confirm',
      );
    }
    final oweSubtitle = oweParts.isEmpty ? 'Nothing due' : oweParts.join(' · ');

    final collectParts = <String>[];
    if (balances.pendingConfirmationsIncomingCount > 0) {
      collectParts.add(
        '${balances.pendingConfirmationsIncomingCount} to confirm',
      );
    }
    if (balances.owedToYouCount > 0) {
      collectParts.add('${balances.owedToYouCount} open');
    }
    final collectSubtitle = collectParts.isEmpty
        ? 'All collected'
        : collectParts.join(' · ');

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                Icons.account_balance_wallet_rounded,
                size: 18,
                color: colors.infoFg,
              ),
              const SizedBox(width: AppSpacing.xs + 4),
              Expanded(
                child: Text(
                  AppStrings.activityFinalOnlyCaption,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: colors.textSecondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              SubscriptionStatusPill(
                label: AppStrings.finalTag,
                icon: Icons.verified_rounded,
                bg: colors.successBadgeBg,
                fg: colors.successFg,
                borderColor: colors.successBorder,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 4),
          LayoutBuilder(
            builder: (context, constraints) {
              final stackVertically = constraints.maxWidth < 300;
              final oweTile = _BalanceTile(
                key: const ValueKey('activity_balance_you_owe'),
                label: AppStrings.activityYouOwe,
                icon: Icons.north_east_rounded,
                amountPaise: balances.youOwePaise,
                subtitle: oweSubtitle,
                bg: balances.youOwePaise > 0
                    ? colors.warningSoftBg
                    : colors.surfaceVariant,
                border: balances.youOwePaise > 0
                    ? colors.warningBorder
                    : colors.border,
                accent: balances.youOwePaise > 0
                    ? colors.warningFg
                    : colors.textSecondary,
                onTap: onTapYouOwe,
              );
              final collectTile = _BalanceTile(
                key: const ValueKey('activity_balance_to_collect'),
                label: AppStrings.activityToCollect,
                icon: Icons.south_west_rounded,
                amountPaise: balances.owedToYouPaise,
                subtitle: collectSubtitle,
                bg: balances.owedToYouPaise > 0
                    ? colors.primarySoftBg
                    : colors.surfaceVariant,
                border: balances.owedToYouPaise > 0
                    ? colors.primaryBorder
                    : colors.border,
                accent: balances.owedToYouPaise > 0
                    ? colors.primaryFg
                    : colors.textSecondary,
                onTap: onTapToCollect,
              );

              if (stackVertically) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    oweTile,
                    const SizedBox(height: AppSpacing.sm),
                    collectTile,
                  ],
                );
              }
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: oweTile),
                  const SizedBox(width: AppSpacing.sm + 2),
                  Expanded(child: collectTile),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _BalanceTile extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.amountPaise,
    required this.subtitle,
    required this.bg,
    required this.border,
    required this.accent,
    required this.onTap,
    super.key,
  });

  final String label;
  final IconData icon;
  final int amountPaise;
  final String subtitle;
  final Color bg;
  final Color border;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Semantics(
      button: true,
      label: '$label, ${CurrencyFormatter.formatPaise(amountPaise)}, $subtitle',
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(color: border),
        ),
        child: InkWell(
          onTap: () {
            unawaited(HapticFeedbackService.selection());
            onTap();
          },
          borderRadius: AppRadius.roundedMd,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 4,
                vertical: AppSpacing.sm + 2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 15, color: accent),
                      const SizedBox(width: AppSpacing.xs),
                      Expanded(
                        child: Text(
                          label,
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs + 2),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: AnimatedPaiseCounter(
                      amountPaise: amountPaise,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.3,
                        color: colors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs + 1),
                  Text(
                    subtitle,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w600,
                      fontFeatures: const [FontFeature.tabularFigures()],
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
}

/// Two-option segmented switch toggling between `Action` and `All Splits`.
class ActivitySegmentSwitch extends StatelessWidget {
  const new({
    required this.selectedIndex,
    required this.actionCount,
    required this.onChanged,
    super.key,
  });

  final int selectedIndex;
  final int actionCount;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.surfaceVariant,
        borderRadius: AppRadius.roundedFull,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
              key: const ValueKey('activity_segment_action'),
              label: AppStrings.activityTabAction,
              badgeCount: actionCount,
              selected: selectedIndex == 0,
              duration: duration,
              theme: theme,
              colors: colors,
              onTap: () => onChanged(0),
            ),
          ),
          Expanded(
            child: _SegmentButton(
              key: const ValueKey('activity_segment_all'),
              label: AppStrings.activityTabAllSplits,
              badgeCount: 0,
              selected: selectedIndex == 1,
              duration: duration,
              theme: theme,
              colors: colors,
              onTap: () => onChanged(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const new({
    required this.label,
    required this.badgeCount,
    required this.selected,
    required this.duration,
    required this.theme,
    required this.colors,
    required this.onTap,
    super.key,
  });

  final String label;
  final int badgeCount;
  final bool selected;
  final Duration duration;
  final ThemeData theme;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final semanticsLabel = badgeCount > 0
        ? '$label, $badgeCount items need attention'
        : label;

    return Semantics(
      button: true,
      selected: selected,
      label: semanticsLabel,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (!selected) {
              unawaited(HapticFeedbackService.selection());
              onTap();
            }
          },
          borderRadius: AppRadius.roundedFull,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 48),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 4,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              color: selected ? colors.surface : Colors.transparent,
              borderRadius: AppRadius.roundedFull,
              border: selected ? Border.all(color: colors.infoBorder) : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: selected ? colors.infoFg : colors.textSecondary,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    ),
                  ),
                ),
                if (badgeCount > 0) ...[
                  const SizedBox(width: AppSpacing.xs + 2),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: selected
                          ? colors.actionInfoBg
                          : colors.neutralBadgeBg,
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: Text(
                      badgeCount > 99 ? '99+' : '$badgeCount',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: selected
                            ? AppColors.white
                            : colors.textSecondary,
                        fontWeight: FontWeight.w800,
                        fontSize: 10,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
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

/// Section header matching Home's clean icon badge + bold title + tabular count.
class ActivitySectionHeader extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    this.trailingText,
    super.key,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String? trailingText;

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
          ),
          child: Icon(icon, size: 17, color: iconFg),
        ),
        const SizedBox(width: AppSpacing.sm + 2),
        Expanded(
          child: Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
              color: colors.textPrimary,
            ),
          ),
        ),
        if (trailingText != null && trailingText!.isNotEmpty) ...[
          const SizedBox(width: AppSpacing.sm),
          Text(
            trailingText!,
            style: theme.textTheme.labelMedium?.copyWith(
              color: colors.textMuted,
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ],
    );
  }
}

typedef _SessionVisualSpec = ({
  String statusLabel,
  IconData statusIcon,
  Color statusBg,
  Color statusFg,
  Color borderColor,
  String contextCopy,
  int displayAmountPaise,
  String amountCaption,
});

_SessionVisualSpec _resolveSessionVisual(
  ActivitySessionItem item,
  AppSemanticColors colors,
) {
  final isUnaccepted = !item.isHost && !item.myAccepted;
  if (isUnaccepted) {
    return (
      statusLabel: AppStrings.activeSplitNotAcceptedPill,
      statusIcon: Icons.mark_email_unread_rounded,
      statusBg: colors.warningBadgeBg,
      statusFg: colors.warningFg,
      borderColor: colors.warningBorder,
      contextCopy: item.myAssignedItemNames.isNotEmpty
          ? item.myAssignedItemNames.join(', ')
          : 'Tap to review & accept',
      displayAmountPaise: item.totalPaise,
      amountCaption: 'Bill total',
    );
  }

  switch (item.status) {
    case SessionStatus.draft:
      final needsBill =
          item.category.isSubscription &&
          item.templateId != null &&
          item.totalPaise == 0;
      return (
        statusLabel: needsBill
            ? AppStrings.activityStatusBillDue
            : AppStrings.foodBillDraftBadge,
        statusIcon: needsBill
            ? Icons.document_scanner_rounded
            : Icons.edit_note_rounded,
        statusBg: needsBill ? colors.infoSoftBg : colors.warningBadgeBg,
        statusFg: needsBill ? colors.infoFg : colors.warningFg,
        borderColor: needsBill ? colors.infoBorder : colors.border,
        contextCopy: needsBill ? 'Enter or scan bill' : 'Saved draft',
        displayAmountPaise: item.totalPaise,
        amountCaption: needsBill ? 'Pending' : 'Draft',
      );
    case SessionStatus.reviewing:
      return (
        statusLabel: AppStrings.activeSplitReviewingPill,
        statusIcon: Icons.fact_check_rounded,
        statusBg: colors.warningBadgeBg,
        statusFg: colors.warningFg,
        borderColor: colors.warningBorder,
        contextCopy:
            '${item.participantCount} joined · '
            '${item.completedCount}/${item.participantCount} done',
        displayAmountPaise: item.totalPaise,
        amountCaption: 'Estimated',
      );
    case SessionStatus.active:
      return (
        statusLabel: AppStrings.activeSplitLivePill,
        statusIcon: Icons.bolt_rounded,
        statusBg: colors.infoSoftBg,
        statusFg: colors.infoFg,
        borderColor: colors.infoBorder,
        contextCopy:
            '${item.participantCount} joined · '
            '${item.completedCount}/${item.participantCount} done',
        displayAmountPaise: item.totalPaise,
        amountCaption: 'Bill total',
      );
    case SessionStatus.cancelled:
      return (
        statusLabel: AppStrings.activityStatusCancelled,
        statusIcon: Icons.block_rounded,
        statusBg: colors.neutralBadgeBg,
        statusFg: colors.neutralBadgeFg,
        borderColor: colors.border,
        contextCopy: 'No final amounts created',
        displayAmountPaise: item.totalPaise,
        amountCaption: 'Cancelled',
      );
    case SessionStatus.finalized:
      return _resolveFinalizedVisual(item, colors);
  }
}

_SessionVisualSpec _resolveFinalizedVisual(
  ActivitySessionItem item,
  AppSemanticColors colors,
) {
  if (item.isSettled) {
    final myAmt = (!item.isHost && (item.myFinalAmountPaise ?? 0) > 0)
        ? item.myFinalAmountPaise!
        : item.totalPaise;
    return (
      statusLabel: AppStrings.activityStatusSettled,
      statusIcon: Icons.check_circle_rounded,
      statusBg: colors.successBadgeBg,
      statusFg: colors.successFg,
      borderColor: colors.border,
      contextCopy: 'All settled',
      displayAmountPaise: myAmt,
      amountCaption: (!item.isHost && (item.myFinalAmountPaise ?? 0) > 0)
          ? AppStrings.finalTag
          : 'Bill total',
    );
  }

  final isTransferPayee =
      item.hasTransfers &&
      (item.myFinalAmountPaise ?? 0) == 0 &&
      item.outstandingPaise > 0;
  if (item.isHost || isTransferPayee) {
    if (item.pendingConfirmationCount > 0) {
      return (
        statusLabel: AppStrings.activeSplitConfirmPill,
        statusIcon: Icons.verified_user_rounded,
        statusBg: colors.warningBadgeBg,
        statusFg: colors.warningFg,
        borderColor: colors.warningBorder,
        contextCopy:
            '${item.pendingConfirmationCount} awaiting your confirmation',
        displayAmountPaise: item.outstandingPaise > 0
            ? item.outstandingPaise
            : item.totalPaise,
        amountCaption: item.outstandingPaise > 0 ? 'To collect' : 'Bill total',
      );
    }
    return (
      statusLabel: AppStrings.activeSplitSettlingPill,
      statusIcon: Icons.schedule_rounded,
      statusBg: colors.tealSoftBg,
      statusFg: colors.tealFg,
      borderColor: colors.tealBorder,
      contextCopy:
          '${item.unpaidCount} remaining'
          '${item.payLaterCount > 0 ? ' · ${item.payLaterCount} Pay Later' : ''}',
      displayAmountPaise: item.outstandingPaise > 0
          ? item.outstandingPaise
          : item.totalPaise,
      amountCaption: item.outstandingPaise > 0 ? 'To collect' : 'Bill total',
    );
  }

  final myAmt = item.myFinalAmountPaise ?? 0;
  if (item.myPayStatus == PayStatus.pending) {
    return (
      statusLabel: AppStrings.activeSplitPendingPill,
      statusIcon: Icons.hourglass_top_rounded,
      statusBg: colors.infoSoftBg,
      statusFg: colors.infoFg,
      borderColor: colors.infoBorder,
      contextCopy: 'Waiting for ${item.hostDisplayName} to confirm',
      displayAmountPaise: myAmt > 0 ? myAmt : item.totalPaise,
      amountCaption: myAmt > 0 ? AppStrings.finalTag : 'Bill total',
    );
  }
  if (item.myPayPreference == PayPreference.payLater) {
    return (
      statusLabel: AppStrings.activityStatusPayLater,
      statusIcon: Icons.event_note_rounded,
      statusBg: colors.warningBadgeBg,
      statusFg: colors.warningFg,
      borderColor: colors.warningBorder,
      contextCopy: 'Owed to ${item.hostDisplayName}',
      displayAmountPaise: myAmt > 0 ? myAmt : item.totalPaise,
      amountCaption: myAmt > 0 ? AppStrings.finalTag : 'Bill total',
    );
  }
  return (
    statusLabel: AppStrings.activityStatusUnpaid,
    statusIcon: Icons.payments_rounded,
    statusBg: colors.warningBadgeBg,
    statusFg: colors.warningFg,
    borderColor: colors.warningBorder,
    contextCopy: 'Owed to ${item.hostDisplayName}',
    displayAmountPaise: myAmt > 0 ? myAmt : item.totalPaise,
    amountCaption: myAmt > 0 ? AppStrings.finalTag : 'Bill total',
  );
}

Color _categorySoftBg(SessionCategory cat, AppSemanticColors colors) {
  switch (cat) {
    case SessionCategory.food:
      return colors.secondarySoftBg;
    case SessionCategory.travelTransit:
    case SessionCategory.travelRide:
      return colors.infoSoftBg;
    case SessionCategory.subscription:
      return colors.primarySoftBg;
    case SessionCategory.otherPurchase:
    case SessionCategory.otherTicket:
      return colors.berrySoftBg;
  }
}

Color _categoryFg(SessionCategory cat, AppSemanticColors colors) {
  switch (cat) {
    case SessionCategory.food:
      return colors.secondaryFg;
    case SessionCategory.travelTransit:
    case SessionCategory.travelRide:
      return colors.infoFg;
    case SessionCategory.subscription:
      return colors.primaryFg;
    case SessionCategory.otherPurchase:
    case SessionCategory.otherTicket:
      return colors.berryFg;
  }
}

/// Primary unified session card used across both `Action` and `All Splits`.
class ActivitySessionCard extends StatelessWidget {
  const new({
    required this.item,
    required this.onTap,
    this.isLoading = false,
    super.key,
  });

  final ActivitySessionItem item;
  final VoidCallback onTap;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final spec = _resolveSessionVisual(item, colors);
    final icon = resolveHomeSessionIcon(item.toSessionModel());
    final relTime = formatRelativeUpdated(
      item.finalizedAt ?? item.updatedAt ?? item.createdAt,
    );
    final roleLabel = item.isHost
        ? AppStrings.activeSplitHostBadge
        : AppStrings.activeSplitJoinedBadge;

    return Semantics(
      button: true,
      label:
          '${item.title}, ${spec.statusLabel}, '
          '${CurrencyFormatter.formatPaise(spec.displayAmountPaise)}, '
          '${spec.amountCaption}',
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: spec.borderColor),
        ),
        child: InkWell(
          onTap: isLoading ? null : onTap,
          borderRadius: AppRadius.roundedLg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 6,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _categorySoftBg(item.category, colors),
                      borderRadius: AppRadius.roundedSm,
                    ),
                    child: Icon(
                      icon,
                      size: 20,
                      color: _categoryFg(item.category, colors),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              item.title,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                                color: colors.textPrimary,
                              ),
                            ),
                            if (item.cycleKey != null &&
                                item.cycleKey!.isNotEmpty)
                              Text(
                                '· ${item.cycleKey}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.textMuted,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: AppSpacing.xxs + 1,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _TonalPill(
                              icon: spec.statusIcon,
                              label: spec.statusLabel,
                              bg: spec.statusBg,
                              fg: spec.statusFg,
                            ),
                            _TonalPill(
                              label: roleLabel,
                              bg: colors.surfaceVariant,
                              fg: colors.textSecondary,
                            ),
                            if (item.latestNudgeKind != null)
                              _TonalPill(
                                icon: Icons.notifications_active_rounded,
                                label: item.latestNudgeKind!.label,
                                bg: colors.errorSoftBg,
                                fg: colors.errorFg,
                              ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xxs + 2),
                        Text(
                          relTime != null
                              ? '${spec.contextCopy} · $relTime'
                              : spec.contextCopy,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        CurrencyFormatter.formatPaise(spec.displayAmountPaise),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        spec.amountCaption,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: spec.amountCaption == AppStrings.finalTag
                              ? colors.successFg
                              : colors.textMuted,
                          fontWeight: FontWeight.w700,
                          fontSize: 10,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  if (isLoading)
                    SpliqoProgressIndicator.compact(
                      size: 18,
                      color: colors.infoFg,
                    )
                  else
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
      ),
    );
  }
}

/// Standalone multi-payer transfer card (`session_transfers`).
class ActivityTransferCard extends StatelessWidget {
  const new({required this.transfer, required this.onTap, super.key});

  final ActivityTransferItem transfer;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isOutgoing = transfer.direction == ActivityTransferDirection.outgoing;
    final headline = isOutgoing
        ? 'Pay ${transfer.toName}'
        : '${transfer.fromName} owes you';
    final avatarName = isOutgoing ? transfer.toName : transfer.fromName;

    final String statusLabel;
    final IconData statusIcon;
    final Color statusBg;
    final Color statusFg;
    final Color borderColor;

    if (transfer.payStatus == PayStatus.paid) {
      statusLabel = AppStrings.activityStatusSettled;
      statusIcon = Icons.check_circle_rounded;
      statusBg = colors.successBadgeBg;
      statusFg = colors.successFg;
      borderColor = colors.border;
    } else if (transfer.payStatus == PayStatus.pending) {
      statusLabel = isOutgoing
          ? AppStrings.activeSplitPendingPill
          : AppStrings.activeSplitConfirmPill;
      statusIcon = isOutgoing
          ? Icons.hourglass_top_rounded
          : Icons.verified_user_rounded;
      statusBg = isOutgoing ? colors.infoSoftBg : colors.warningBadgeBg;
      statusFg = isOutgoing ? colors.infoFg : colors.warningFg;
      borderColor = isOutgoing ? colors.infoBorder : colors.warningBorder;
    } else {
      statusLabel = isOutgoing
          ? AppStrings.activityStatusUnpaid
          : AppStrings.activeSplitSettlingPill;
      statusIcon = isOutgoing ? Icons.payments_rounded : Icons.schedule_rounded;
      statusBg = isOutgoing ? colors.warningBadgeBg : colors.tealSoftBg;
      statusFg = isOutgoing ? colors.warningFg : colors.tealFg;
      borderColor = isOutgoing ? colors.warningBorder : colors.tealBorder;
    }

    return Semantics(
      button: true,
      label:
          '$headline, ${transfer.sessionTitle}, $statusLabel, '
          '${CurrencyFormatter.formatPaise(transfer.amountPaise)} Final',
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: borderColor),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 6,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  ParticipantAvatar(
                    seed: '${transfer.sessionId}_$avatarName',
                    displayName: avatarName,
                    radius: 20,
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          headline,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs + 2),
                        Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: AppSpacing.xxs + 1,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _TonalPill(
                              icon: statusIcon,
                              label: statusLabel,
                              bg: statusBg,
                              fg: statusFg,
                            ),
                            _TonalPill(
                              icon: Icons.swap_horiz_rounded,
                              label: 'Split transfer',
                              bg: colors.surfaceVariant,
                              fg: colors.textSecondary,
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xxs + 2),
                        Text(
                          transfer.sessionTitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        CurrencyFormatter.formatPaise(transfer.amountPaise),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        AppStrings.finalTag,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.successFg,
                          fontWeight: FontWeight.w700,
                          fontSize: 10,
                        ),
                      ),
                    ],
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
      ),
    );
  }
}

/// Bundled overdue subscription card with inline **Pay All** action.
class ActivityOverdueBundleCard extends StatelessWidget {
  const new({
    required this.bundle,
    required this.nudgesBySessionId,
    required this.onPayAll,
    super.key,
  });

  final OverdueHostBundle bundle;
  final Map<String, ActivityNudgeKind> nudgesBySessionId;
  final VoidCallback onPayAll;

  ActivityNudgeKind? get _strongestNudge {
    if (bundle.cycles.any(
      (c) => nudgesBySessionId[c.sessionId] == ActivityNudgeKind.day7,
    )) {
      return ActivityNudgeKind.day7;
    }
    if (bundle.cycles.any(
      (c) => nudgesBySessionId[c.sessionId] == ActivityNudgeKind.day3,
    )) {
      return ActivityNudgeKind.day3;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final hasUnpaid = bundle.unpaidCycles.isNotEmpty;
    final nudge = _strongestNudge;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.warningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ParticipantAvatar(
                seed: bundle.hostId,
                displayName: bundle.hostDisplayName,
                isHost: true,
                radius: 20,
              ),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Subscriptions owed to ${bundle.hostDisplayName}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xxs + 1),
                    Wrap(
                      spacing: AppSpacing.xs + 2,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          '${bundle.cycles.length} '
                          '${bundle.cycles.length == 1 ? 'cycle' : 'cycles'}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                        if (nudge != null)
                          _TonalPill(
                            icon: Icons.notifications_active_rounded,
                            label: nudge.label,
                            bg: colors.errorSoftBg,
                            fg: colors.errorFg,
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
                    CurrencyFormatter.formatPaise(bundle.totalAmountPaise),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: colors.warningFg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    AppStrings.finalTag,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.successFg,
                      fontWeight: FontWeight.w700,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ),
          if (bundle.cycles.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.sm),
            Divider(height: 1, color: colors.border),
            const SizedBox(height: AppSpacing.xs + 2),
            for (final cycle in bundle.cycles)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  children: [
                    Icon(
                      subscriptionIconForKey(cycle.iconKey),
                      size: 16,
                      color: subscriptionPaletteForKey(
                        colors,
                        cycle.iconKey,
                      ).fg,
                    ),
                    const SizedBox(width: AppSpacing.xs + 4),
                    Expanded(
                      child: Text(
                        cycle.cycleKey != null
                            ? '${cycle.templateTitle} (${cycle.cycleKey})'
                            : cycle.templateTitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Text(
                      CurrencyFormatter.formatPaise(cycle.amountPaise),
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.textSecondary,
                        fontWeight: FontWeight.w700,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: AppSpacing.sm + 4),
          FilledButton.icon(
            onPressed: hasUnpaid ? onPayAll : null,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: colors.actionPrimaryBg,
              foregroundColor: AppColors.white,
              disabledBackgroundColor: colors.actionDisabledBg,
              disabledForegroundColor: colors.actionDisabledFg,
            ),
            icon: Icon(
              hasUnpaid ? Icons.layers_rounded : Icons.hourglass_top_rounded,
              size: 18,
            ),
            label: Text(
              hasUnpaid
                  ? 'Pay All (${CurrencyFormatter.formatPaise(bundle.unpaidTotalPaise)})'
                  : 'Waiting for host to confirm',
            ),
          ),
        ],
      ),
    );
  }
}

/// Host batch confirmation card for pending subscription cycle payments.
class ActivityHostPendingSubCard extends StatelessWidget {
  const new({
    required this.bundle,
    required this.isBusy,
    required this.onConfirmAll,
    super.key,
  });

  final HostPendingMemberBundle bundle;
  final bool isBusy;
  final VoidCallback onConfirmAll;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final count = bundle.cycles.length;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.warningBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ParticipantAvatar(
                seed: bundle.memberUserId ?? bundle.memberDisplayName,
                displayName: bundle.memberDisplayName,
                radius: 20,
              ),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bundle.memberDisplayName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$count subscription '
                      '${count == 1 ? 'cycle' : 'cycles'} marked sent',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                CurrencyFormatter.formatPaise(bundle.totalAmountPaise),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w900,
                  color: colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          FilledButton.icon(
            onPressed: isBusy ? null : onConfirmAll,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: colors.actionTealBg,
              foregroundColor: AppColors.white,
            ),
            icon: isBusy
                ? const SpliqoProgressIndicator.compact(
                    size: 16,
                    color: AppColors.white,
                  )
                : const Icon(Icons.check_circle_rounded, size: 18),
            label: Text(
              count == 1 ? 'Confirm Payment' : 'Confirm All ($count)',
            ),
          ),
        ],
      ),
    );
  }
}

/// Action card for a host-only Variable recurring bill draft awaiting input.
class ActivityVariableBillCard extends StatelessWidget {
  const new({required this.draft, required this.onTap, super.key});

  final SubscriptionCycleSummary draft;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Semantics(
      button: true,
      label: '${draft.title}, variable bill ready to enter',
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: colors.infoBorder),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 6,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.infoSoftBg,
                      borderRadius: AppRadius.roundedSm,
                    ),
                    child: Icon(
                      Icons.document_scanner_rounded,
                      size: 20,
                      color: colors.infoFg,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          draft.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs + 2),
                        Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _TonalPill(
                              icon: Icons.edit_calendar_rounded,
                              label: AppStrings.activityStatusBillDue,
                              bg: colors.infoSoftBg,
                              fg: colors.infoFg,
                            ),
                            if (draft.cycleKey != null)
                              Text(
                                draft.cycleKey!,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.textMuted,
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Scan or enter this cycle total',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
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
      ),
    );
  }
}

/// Compact card for upcoming recurring subscriptions due within 30 days.
class ActivityUpcomingSubscriptionCard extends StatelessWidget {
  const new({required this.item, required this.onTap, super.key});

  final ActivityUpcomingSubscriptionItem item;
  final VoidCallback onTap;

  String _dueLabel() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final due = DateTime(
      item.nextRunDate.year,
      item.nextRunDate.month,
      item.nextRunDate.day,
    );
    final days = due.difference(today).inDays;
    if (days <= 0) {
      return 'Due today';
    }
    if (days == 1) {
      return 'Tomorrow';
    }
    return 'In ${days}d';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final pal = subscriptionPaletteForKey(colors, item.iconKey);
    final dueLabel = _dueLabel();

    return Semantics(
      button: true,
      label: '${item.title}, upcoming ${item.cadence.label}, $dueLabel',
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: colors.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 6,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: pal.softBg,
                      borderRadius: AppRadius.roundedSm,
                    ),
                    child: Icon(
                      subscriptionIconForKey(item.iconKey),
                      size: 20,
                      color: pal.fg,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs + 2),
                        Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: 2,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            _TonalPill(
                              icon: Icons.event_repeat_rounded,
                              label: dueLabel,
                              bg: dueLabel == 'Due today'
                                  ? colors.warningBadgeBg
                                  : colors.tealSoftBg,
                              fg: dueLabel == 'Due today'
                                  ? colors.warningFg
                                  : colors.tealFg,
                            ),
                            Text(
                              '${item.cadence.label} · '
                              '${item.mode.label}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    item.defaultAmountPaise != null
                        ? CurrencyFormatter.formatPaise(
                            item.defaultAmountPaise!,
                          )
                        : 'Variable',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: item.defaultAmountPaise != null
                          ? colors.textPrimary
                          : colors.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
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
      ),
    );
  }
}

/// Single-row status and category filter bar for `All Splits` using modal
/// bottom sheets (zero horizontal scrolling or edge clipping).
class ActivityFilterBar extends StatelessWidget {
  const new({
    required this.selectedStatus,
    required this.selectedCategory,
    required this.onStatusChanged,
    required this.onCategoryChanged,
    this.onClear,
    super.key,
  });

  final ActivityFilterStatus selectedStatus;
  final ActivityFilterCategory selectedCategory;
  final ValueChanged<ActivityFilterStatus> onStatusChanged;
  final ValueChanged<ActivityFilterCategory> onCategoryChanged;
  final VoidCallback? onClear;

  bool get _hasActiveFilters =>
      selectedStatus != ActivityFilterStatus.all ||
      selectedCategory != ActivityFilterCategory.all;

  IconData _statusIcon(ActivityFilterStatus status) {
    switch (status) {
      case ActivityFilterStatus.all:
        return Icons.filter_list_rounded;
      case ActivityFilterStatus.unpaid:
        return Icons.payments_rounded;
      case ActivityFilterStatus.live:
        return Icons.bolt_rounded;
      case ActivityFilterStatus.settled:
        return Icons.check_circle_rounded;
      case ActivityFilterStatus.drafts:
        return Icons.edit_note_rounded;
      case ActivityFilterStatus.cancelled:
        return Icons.block_rounded;
    }
  }

  String _statusSubtitle(ActivityFilterStatus status) {
    switch (status) {
      case ActivityFilterStatus.all:
        return 'Show every split';
      case ActivityFilterStatus.unpaid:
        return 'Pending payments & confirmations';
      case ActivityFilterStatus.live:
        return 'Active & reviewing rooms';
      case ActivityFilterStatus.settled:
        return 'Fully completed splits';
      case ActivityFilterStatus.drafts:
        return 'Saved host drafts';
      case ActivityFilterStatus.cancelled:
        return 'Cancelled without charges';
    }
  }

  IconData _categoryIcon(ActivityFilterCategory cat) {
    switch (cat) {
      case ActivityFilterCategory.all:
        return Icons.category_rounded;
      case ActivityFilterCategory.food:
        return Icons.restaurant_rounded;
      case ActivityFilterCategory.travel:
        return Icons.directions_transit_rounded;
      case ActivityFilterCategory.subscription:
        return Icons.autorenew_rounded;
      case ActivityFilterCategory.otherPurchase:
        return Icons.shopping_bag_rounded;
      case ActivityFilterCategory.otherTicket:
        return Icons.confirmation_number_rounded;
    }
  }

  Future<void> _openStatusPicker(BuildContext context) async {
    final colors = AppSemanticColors.of(context);
    final picked = await _showActivityFilterSheet<ActivityFilterStatus>(
      context: context,
      title: 'Filter by status',
      selectedValue: selectedStatus,
      accentBg: colors.infoSoftBg,
      accentBorder: colors.infoBorder,
      accentFg: colors.infoFg,
      options: [
        for (final status in ActivityFilterStatus.values)
          _FilterSheetOption<ActivityFilterStatus>(
            key: ValueKey('activity_filter_status_${status.apiValue}'),
            value: status,
            label: status.label,
            subtitle: _statusSubtitle(status),
            icon: _statusIcon(status),
          ),
      ],
    );
    if (picked != null && picked != selectedStatus) {
      onStatusChanged(picked);
    }
  }

  Future<void> _openCategoryPicker(BuildContext context) async {
    final colors = AppSemanticColors.of(context);
    final picked = await _showActivityFilterSheet<ActivityFilterCategory>(
      context: context,
      title: 'Filter by type',
      selectedValue: selectedCategory,
      accentBg: colors.primarySoftBg,
      accentBorder: colors.primaryBorder,
      accentFg: colors.primaryFg,
      options: [
        for (final cat in ActivityFilterCategory.values)
          _FilterSheetOption<ActivityFilterCategory>(
            key: ValueKey('activity_filter_cat_${cat.apiValue}'),
            value: cat,
            label: cat.label,
            icon: _categoryIcon(cat),
          ),
      ],
    );
    if (picked != null && picked != selectedCategory) {
      onCategoryChanged(picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final statusActive = selectedStatus != ActivityFilterStatus.all;
    final categoryActive = selectedCategory != ActivityFilterCategory.all;

    return Row(
      children: [
        Expanded(
          child: _FilterDropdownTrigger(
            key: const ValueKey('activity_filter_status_trigger'),
            icon: _statusIcon(selectedStatus),
            label: statusActive ? selectedStatus.label : 'All statuses',
            semanticsLabel: 'Status filter: ${selectedStatus.label}',
            active: statusActive,
            activeBg: colors.infoSoftBg,
            activeBorder: colors.infoBorder,
            activeFg: colors.infoFg,
            onTap: () => unawaited(_openStatusPicker(context)),
          ),
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: _FilterDropdownTrigger(
            key: const ValueKey('activity_filter_cat_trigger'),
            icon: _categoryIcon(selectedCategory),
            label: selectedCategory.label,
            semanticsLabel: 'Type filter: ${selectedCategory.label}',
            active: categoryActive,
            activeBg: colors.primarySoftBg,
            activeBorder: colors.primaryBorder,
            activeFg: colors.primaryFg,
            onTap: () => unawaited(_openCategoryPicker(context)),
          ),
        ),
        if (_hasActiveFilters && onClear != null) ...[
          const SizedBox(width: AppSpacing.xs),
          IconButton(
            key: const ValueKey('activity_filter_clear_btn'),
            tooltip: AppStrings.activityClearFiltersCTA,
            onPressed: () {
              unawaited(HapticFeedbackService.selection());
              onClear!();
            },
            style: IconButton.styleFrom(
              minimumSize: const Size(48, 48),
              backgroundColor: colors.surface,
              foregroundColor: colors.textSecondary,
              side: BorderSide(color: colors.border),
              shape: const RoundedRectangleBorder(
                borderRadius: AppRadius.roundedMd,
              ),
            ),
            icon: const Icon(Icons.close_rounded, size: 18),
          ),
        ],
      ],
    );
  }
}

class _FilterDropdownTrigger extends StatelessWidget {
  const new({
    required this.icon,
    required this.label,
    required this.semanticsLabel,
    required this.active,
    required this.activeBg,
    required this.activeBorder,
    required this.activeFg,
    required this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final String semanticsLabel;
  final bool active;
  final Color activeBg;
  final Color activeBorder;
  final Color activeFg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final fg = active ? activeFg : colors.textPrimary;

    return Semantics(
      button: true,
      label: semanticsLabel,
      excludeSemantics: true,
      child: Material(
        color: active ? activeBg : colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(color: active ? activeBorder : colors.border),
        ),
        child: InkWell(
          borderRadius: AppRadius.roundedMd,
          onTap: () {
            unawaited(HapticFeedbackService.selection());
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 4,
                vertical: AppSpacing.sm,
              ),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: 17,
                    color: active ? activeFg : colors.textMuted,
                  ),
                  const SizedBox(width: AppSpacing.xs + 4),
                  Expanded(
                    child: Text(
                      label,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fg,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xxs),
                  Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 18,
                    color: active ? activeFg : colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FilterSheetOption<T> {
  const new({
    required this.value,
    required this.label,
    required this.icon,
    this.subtitle,
    this.key,
  });

  final Key? key;
  final T value;
  final String label;
  final String? subtitle;
  final IconData icon;
}

Future<T?> _showActivityFilterSheet<T>({
  required BuildContext context,
  required String title,
  required T selectedValue,
  required Color accentBg,
  required Color accentBorder,
  required Color accentFg,
  required List<_FilterSheetOption<T>> options,
}) {
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      final theme = Theme.of(sheetContext);
      final colors = AppSemanticColors.of(sheetContext);

      return Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
        ),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: AppSpacing.sm),
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.borderStrong,
                    borderRadius: AppRadius.roundedFull,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm + 4,
                  AppSpacing.sm,
                  AppSpacing.xs + 4,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                      ),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: colors.border),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(AppSpacing.md),
                  itemCount: options.length,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.xs + 2),
                  itemBuilder: (_, index) {
                    final option = options[index];
                    final isSelected = option.value == selectedValue;

                    return Semantics(
                      button: true,
                      selected: isSelected,
                      child: Material(
                        key: option.key,
                        color: isSelected ? accentBg : colors.surfaceVariant,
                        shape: RoundedRectangleBorder(
                          borderRadius: AppRadius.roundedMd,
                          side: BorderSide(
                            color: isSelected ? accentBorder : colors.border,
                          ),
                        ),
                        child: InkWell(
                          borderRadius: AppRadius.roundedMd,
                          onTap: () {
                            unawaited(HapticFeedbackService.selection());
                            Navigator.of(sheetContext).pop(option.value);
                          },
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 52),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm + 6,
                                vertical: AppSpacing.sm + 2,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    option.icon,
                                    size: 20,
                                    color: isSelected
                                        ? accentFg
                                        : colors.textSecondary,
                                  ),
                                  const SizedBox(width: AppSpacing.sm + 4),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          option.label,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                color: isSelected
                                                    ? accentFg
                                                    : colors.textPrimary,
                                                fontWeight: isSelected
                                                    ? FontWeight.w800
                                                    : FontWeight.w600,
                                              ),
                                        ),
                                        if (option.subtitle != null) ...[
                                          const SizedBox(height: 1),
                                          Text(
                                            option.subtitle!,
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: colors.textSecondary,
                                                ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (isSelected) ...[
                                    const SizedBox(width: AppSpacing.sm),
                                    Icon(
                                      Icons.check_rounded,
                                      size: 20,
                                      color: accentFg,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// Tonal skeleton placeholders displayed during initial loads.
class ActivityLoadingSkeleton extends StatelessWidget {
  const new({this.includeBalanceStrip = true, super.key});

  final bool includeBalanceStrip;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (includeBalanceStrip) ...[
          Container(
            height: 132,
            decoration: BoxDecoration(
              color: colors.surfaceVariant,
              borderRadius: AppRadius.roundedLg,
              border: Border.all(color: colors.border),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
        ],
        for (var i = 0; i < 3; i++) ...[
          if (i > 0) const SizedBox(height: AppSpacing.sm),
          Container(
            height: 76,
            decoration: BoxDecoration(
              color: colors.surfaceVariant,
              borderRadius: AppRadius.roundedLg,
              border: Border.all(color: colors.border),
            ),
          ),
        ],
      ],
    );
  }
}

/// Reusable teaching empty / caught-up / error card for the Activity tab.
class ActivityEmptyCard extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
    this.isError = false,
    super.key,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final String title;
  final String subtitle;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.xl),
      decoration: BoxDecoration(
        color: isError ? colors.errorSoftBg : colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: isError ? colors.errorBorder : colors.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: iconBg,
              borderRadius: AppRadius.roundedMd,
            ),
            child: Icon(icon, size: 28, color: iconFg),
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
          const SizedBox(height: AppSpacing.xs + 2),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.textSecondary,
              height: 1.45,
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: AppSpacing.md + 4),
            OutlinedButton.icon(
              onPressed: onAction,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(160, 48),
                foregroundColor: isError ? colors.errorFg : colors.primaryFg,
                side: BorderSide(
                  color: isError ? colors.errorBorder : colors.primaryBorder,
                  width: 1.5,
                ),
              ),
              icon: Icon(actionIcon ?? Icons.arrow_forward_rounded, size: 18),
              label: Text(actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}

class _TonalPill extends StatelessWidget {
  const new({
    required this.label,
    required this.bg,
    required this.fg,
    this.icon,
  });

  final IconData? icon;
  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs + 3,
        vertical: 2,
      ),
      decoration: BoxDecoration(color: bg, borderRadius: AppRadius.roundedFull),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11, color: fg),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(
                color: fg,
                fontWeight: FontWeight.w800,
                fontSize: 10,
                letterSpacing: 0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
