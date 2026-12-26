import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/constants/feature_flags.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';

/// Sub-category option returned by [OthersCategoryDialog].
enum OthersSubCategory { events, tickets, purchases }

/// Dialog opened when tapping the Others category card on Home.
///
/// Mirrors `TravelCategoryDialog` with Rich Berry accents:
/// 1. **Events & Group Trips** (DEFERRED — marked Coming Soon)
/// 2. **Event & Movie Tickets** (BookMyShow, concerts, seat tiers, separate F&B)
/// 3. **Casual Purchases** (groceries, gifts, Blinkit, split checkout, quick IOUs)
class OthersCategoryDialog extends StatelessWidget {
  const new({this.eventsEnabled = FeatureFlags.eventsEnabled, super.key});

  /// DEFERRED: Controlled by [FeatureFlags.eventsEnabled] in production.
  final bool eventsEnabled;

  static Future<OthersSubCategory?> show(
    BuildContext context, {
    bool eventsEnabled = FeatureFlags.eventsEnabled,
  }) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return showGeneralDialog<OthersSubCategory>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppStrings.othersDialogCloseTooltip,
      barrierColor: AppColors.scrimDark,
      transitionDuration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 240),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: OthersCategoryDialog(eventsEnabled: eventsEnabled),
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
                          gradient: AppGradients.categoryOthers,
                          borderRadius: AppRadius.roundedMd,
                        ),
                        child: const Icon(
                          Icons.grid_view_rounded,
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
                              AppStrings.othersDialogTitle,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              AppStrings.othersDialogSubtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: AppStrings.othersDialogCloseTooltip,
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
                  _OthersOptionTile(
                    key: const ValueKey('others_option_events'),
                    icon: Icons.celebration_rounded,
                    iconBg: eventsEnabled
                        ? colors.berrySoftBg
                        : colors.surfaceVariant,
                    iconFg: eventsEnabled ? colors.berryFg : colors.textMuted,
                    borderColor: eventsEnabled
                        ? colors.berryBorder
                        : colors.border,
                    title: AppStrings.othersSubEventsTitle,
                    subtitle: AppStrings.othersSubEventsSubtitle,
                    comingSoon: !eventsEnabled,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      if (!eventsEnabled) {
                        SpliqoToast.info(
                          context,
                          AppStrings.eventsComingSoonMessage,
                        );
                        return;
                      }
                      Navigator.of(context).pop(OthersSubCategory.events);
                    },
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _OthersOptionTile(
                    key: const ValueKey('others_option_tickets'),
                    icon: Icons.confirmation_number_rounded,
                    iconBg: colors.infoSoftBg,
                    iconFg: colors.infoFg,
                    borderColor: colors.infoBorder,
                    title: AppStrings.othersSubTicketsTitle,
                    subtitle: AppStrings.othersSubTicketsSubtitle,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      Navigator.of(context).pop(OthersSubCategory.tickets);
                    },
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _OthersOptionTile(
                    key: const ValueKey('others_option_purchases'),
                    icon: Icons.shopping_bag_rounded,
                    iconBg: colors.primarySoftBg,
                    iconFg: colors.primaryFg,
                    borderColor: colors.primaryBorder,
                    title: AppStrings.othersSubPurchasesTitle,
                    subtitle: AppStrings.othersSubPurchasesSubtitle,
                    onTap: () {
                      unawaited(HapticFeedbackService.selection());
                      Navigator.of(context).pop(OthersSubCategory.purchases);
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

class _OthersOptionTile extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.borderColor,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.comingSoon = false,
    super.key,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final Color borderColor;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final bool comingSoon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Semantics(
      button: true,
      label: comingSoon ? '$title, ${AppStrings.comingSoonBadge}' : title,
      child: Material(
        color: colors.surface,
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
                        spacing: AppSpacing.xs + 2,
                        runSpacing: AppSpacing.xxs,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            title,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                              color: comingSoon
                                  ? colors.textSecondary
                                  : colors.textPrimary,
                            ),
                          ),
                          if (comingSoon)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs + 2,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: colors.warningSoftBg,
                                borderRadius: AppRadius.roundedFull,
                                border: Border.all(color: colors.warningBorder),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.schedule_rounded,
                                    size: 12,
                                    color: colors.warningFg,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    AppStrings.comingSoonBadge,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colors.warningFg,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: comingSoon
                              ? colors.textMuted
                              : colors.textSecondary,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                Icon(
                  comingSoon
                      ? Icons.lock_clock_rounded
                      : Icons.chevron_right_rounded,
                  color: iconFg,
                  size: comingSoon ? 20 : 22,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
