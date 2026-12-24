import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';

/// Travel sub-category option returned by [TravelCategoryDialog].
enum TravelSubCategory { autoTaxi, busMetro, train }

/// Dialog opened when tapping the Travel category card on Home.
///
/// Mirrors [FoodBillEntryDialog] using Ocean-Blue Travel accents:
/// 1. **Auto / Taxi** (deferred — displays "Coming soon" badge)
/// 2. **Bus / Metro** (active — unnamed fare buckets)
/// 3. **Train** (active — passenger-wise IRCTC/train tickets)
class TravelCategoryDialog extends StatelessWidget {
  const new({super.key});

  static Future<TravelSubCategory?> show(BuildContext context) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return showGeneralDialog<TravelSubCategory>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppStrings.travelDialogCloseTooltip,
      barrierColor: AppColors.scrimDark,
      transitionDuration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 240),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return const SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.md),
              child: TravelCategoryDialog(),
            ),
          ),
        );
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        if (disableAnimations) {
          return child;
        }
        final fade = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        final scale = Tween<double>(begin: 0.94, end: 1).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutBack),
        );
        return FadeTransition(
          opacity: fade,
          child: ScaleTransition(scale: scale, child: child),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Material(
        color: colors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedXl,
          side: BorderSide(color: colors.border),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedXl,
            boxShadow: isDark ? null : AppShadows.floatingSurface,
          ),
          child: ClipRRect(
            borderRadius: AppRadius.roundedXl,
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(
                          gradient: AppGradients.categoryTravel,
                          borderRadius: AppRadius.roundedMd,
                        ),
                        child: const Icon(
                          Icons.directions_transit_rounded,
                          color: AppColors.white,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md - 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              AppStrings.travelDialogTitle,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              AppStrings.travelDialogSubtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: AppStrings.travelDialogCloseTooltip,
                        onPressed: () => Navigator.of(context).pop(),
                        style: IconButton.styleFrom(
                          minimumSize: const Size(48, 48),
                          foregroundColor: colors.textMuted,
                        ),
                        icon: const Icon(Icons.close_rounded, size: 22),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  _TravelOptionTile(
                    icon: Icons.local_taxi_rounded,
                    iconBg: colors.surfaceVariant,
                    iconFg: colors.textMuted,
                    borderColor: colors.border,
                    title: AppStrings.travelSubAutoTitle,
                    subtitle: AppStrings.travelSubAutoSubtitle,
                    badgeLabel: AppStrings.comingSoonBadge,
                    enabled: false,
                    onTap: () {
                      unawaited(HapticFeedbackService.lightImpact());
                      SpliqoToast.info(
                        context,
                        'Auto / Taxi splitting is coming in the next phase.',
                      );
                    },
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _TravelOptionTile(
                    icon: Icons.directions_bus_rounded,
                    iconBg: colors.infoSoftBg,
                    iconFg: colors.infoFg,
                    borderColor: colors.infoBorder,
                    title: AppStrings.travelSubBusMetroTitle,
                    subtitle: AppStrings.travelSubBusMetroSubtitle,
                    enabled: true,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      Navigator.of(context).pop(TravelSubCategory.busMetro);
                    },
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _TravelOptionTile(
                    icon: Icons.train_rounded,
                    iconBg: colors.primarySoftBg,
                    iconFg: colors.primaryFg,
                    borderColor: colors.primaryBorder,
                    title: AppStrings.travelSubTrainTitle,
                    subtitle: AppStrings.travelSubTrainSubtitle,
                    enabled: true,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      Navigator.of(context).pop(TravelSubCategory.train);
                    },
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

class _TravelOptionTile extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.borderColor,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
    this.badgeLabel,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final Color borderColor;
  final String title;
  final String subtitle;
  final String? badgeLabel;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Material(
      color: enabled ? colors.surface : colors.surfaceVariant.withAlpha(110),
      borderRadius: AppRadius.roundedLg,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedLg,
        child: Container(
          constraints: const BoxConstraints(minHeight: 72),
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedLg,
            border: Border.all(color: borderColor),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: AppRadius.roundedMd,
                ),
                child: Icon(icon, color: iconFg, size: 22),
              ),
              const SizedBox(width: AppSpacing.md - 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: AppSpacing.sm,
                      runSpacing: AppSpacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: enabled
                                ? colors.textPrimary
                                : colors.textSecondary,
                          ),
                        ),
                        if (badgeLabel != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.surfaceVariant,
                              borderRadius: AppRadius.roundedFull,
                              border: Border.all(color: colors.borderStrong),
                            ),
                            child: Text(
                              badgeLabel!,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.textSecondary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
              if (enabled)
                Icon(Icons.chevron_right_rounded, color: iconFg, size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
