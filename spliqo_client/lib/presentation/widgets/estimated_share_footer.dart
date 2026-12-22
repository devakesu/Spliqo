import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Sticky bottom dock displaying the running provisional share adhering to Section 15.3:
/// - Rounded top dock with soft surface separation
/// - Clean "YOUR CURRENT ESTIMATED SHARE" label above pure-integer animated total
/// - Inline items + tax/adj breakdown and picked-item count chip
/// - Full-width tactile "Done Selecting" CTA (or emerald locked banner when completed)
class EstimatedShareFooter extends StatelessWidget {
  const new({
    required this.estimatedSharePaise,
    required this.isCompleted,
    required this.onDoneSelecting,
    this.myItemsSubtotalPaise = 0,
    this.myAdjustmentEstimatePaise = 0,
    this.claimedItemCount,
    this.isLoading = false,
    super.key,
  });

  final int estimatedSharePaise;
  final int myItemsSubtotalPaise;
  final int myAdjustmentEstimatePaise;
  final int? claimedItemCount;
  final bool isCompleted;
  final VoidCallback onDoneSelecting;
  final bool isLoading;

  Future<void> _handleDoneSelecting(BuildContext context) async {
    if (isLoading || isCompleted) {
      return;
    }
    final isZeroItems = claimedItemCount != null && claimedItemCount == 0;
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final formattedEstimate = CurrencyFormatter.formatPaise(
      estimatedSharePaise,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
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
                color: isZeroItems
                    ? colors.warningSoftBg
                    : colors.primarySoftBg,
                borderRadius: AppRadius.roundedSm,
                border: Border.all(
                  color: isZeroItems
                      ? colors.warningBorder
                      : colors.primaryBorder,
                ),
              ),
              child: Icon(
                isZeroItems
                    ? Icons.help_outline_rounded
                    : Icons.check_circle_outline_rounded,
                color: isZeroItems ? colors.warningFg : colors.primaryFg,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpacing.sm + 4),
            Expanded(
              child: Text(
                isZeroItems
                    ? AppStrings.zeroItemsDoneTitle
                    : 'Lock your selection?',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          isZeroItems
              ? AppStrings.zeroItemsDoneMessage
              : 'Your picked items will be locked at an estimated share of $formattedEstimate. Your amount may update as others finish.',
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
                  onPressed: () => Navigator.of(dialogCtx).pop(false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                    foregroundColor: colors.textPrimary,
                    side: BorderSide(color: colors.borderStrong),
                  ),
                  child: const Text(AppStrings.foodBillCancelCTA),
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: ElevatedButton.icon(
                  key: ValueKey(
                    isZeroItems
                        ? 'zero_items_confirm_done_btn'
                        : 'confirm_done_selecting_btn',
                  ),
                  onPressed: () => Navigator.of(dialogCtx).pop(true),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size.fromHeight(46),
                  ),
                  icon: const Icon(Icons.lock_outline_rounded, size: 18),
                  label: Text(
                    isZeroItems
                        ? AppStrings.zeroItemsDoneConfirmCTA
                        : 'Lock In',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }

    unawaited(HapticFeedbackService.impact());
    onDoneSelecting();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    final showBreakdown =
        myItemsSubtotalPaise > 0 && myAdjustmentEstimatePaise != 0;
    final adjSign = myAdjustmentEstimatePaise >= 0 ? '+' : '−';
    final adjFormatted = CurrencyFormatter.formatPaise(
      myAdjustmentEstimatePaise.abs(),
    );

    return DecoratedBox(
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
            AppSpacing.md,
            AppSpacing.md + 4,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Summary row: Estimated total + optional picked count chip
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          AppStrings.estimatedShareTitle,
                          style: theme.textTheme.labelSmall?.copyWith(
                            letterSpacing: 0.65,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: colors.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          isCompleted ? AppStrings.selectionLockedNotice : 'This amount will change as others select items.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            fontSize: 11.5,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      AnimatedPaiseCounter(
                        amountPaise: estimatedSharePaise,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.primaryFg,
                          letterSpacing: -0.4,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (showBreakdown)
                        Text(
                          'Items ${CurrencyFormatter.formatPaise(myItemsSubtotalPaise)} '
                          '$adjSign $adjFormatted adj',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10.5,
                            color: colors.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        )
                      else if (claimedItemCount != null &&
                          claimedItemCount! > 0)
                        Text(
                          '$claimedItemCount ${claimedItemCount == 1 ? "item" : "items"} picked',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10.5,
                            color: colors.textSecondary,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm + 4),

              // Full-width tactile CTA / locked confirmation strip
              AnimatedSwitcher(
                duration: disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: ScaleTransition(
                    scale: Tween<double>(begin: 0.97, end: 1).animate(anim),
                    child: child,
                  ),
                ),
                child: !isCompleted
                    ? SizedBox(
                        key: const ValueKey('done_selecting_cta'),
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: isLoading
                              ? null
                              : () => unawaited(_handleDoneSelecting(context)),
                          icon: isLoading
                              ? const SpliqoProgressIndicator.compact(
                                  size: 18,
                                  color: AppColors.white,
                                )
                              : const Icon(
                                  Icons.check_circle_rounded,
                                  size: 20,
                                ),
                          label: const Text(
                            AppStrings.doneSelectingCTA,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(50),
                            shape: const RoundedRectangleBorder(
                              borderRadius: AppRadius.roundedLg,
                            ),
                          ),
                        ),
                      )
                    : Container(
                        key: const ValueKey('selection_completed_banner'),
                        height: 50,
                        decoration: BoxDecoration(
                          color: colors.successSoftBg,
                          borderRadius: AppRadius.roundedLg,
                          border: Border.all(color: colors.successBorder),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.lock_rounded,
                              size: 18,
                              color: colors.successFg,
                            ),
                            const SizedBox(width: AppSpacing.xs + 4),
                            Text(
                              AppStrings.selectionCompleted,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: colors.successFg,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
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
