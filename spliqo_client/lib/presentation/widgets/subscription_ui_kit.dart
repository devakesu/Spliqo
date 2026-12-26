import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Semantic color bundle for a subscription category icon key.
typedef SubscriptionIconPalette = ({
  Color softBg,
  Color fg,
  Color border,
  Color solidBg,
});

/// Maps a subscription [iconKey] to a theme-aware vibrant semantic palette
/// (light & dark mode safe; zero raw hex values).
SubscriptionIconPalette subscriptionPaletteForKey(
  AppSemanticColors colors,
  String iconKey,
) {
  switch (iconKey) {
    case 'streaming':
    case 'gas':
      return (
        softBg: colors.secondarySoftBg,
        fg: colors.secondaryFg,
        border: colors.secondaryBorder,
        solidBg: colors.actionSecondaryBg,
      );
    case 'wifi':
    case 'water':
    case 'cloud':
      return (
        softBg: colors.infoSoftBg,
        fg: colors.infoFg,
        border: colors.infoBorder,
        solidBg: colors.actionInfoBg,
      );
    case 'rent':
    case 'electricity':
      return (
        softBg: colors.warningSoftBg,
        fg: colors.warningFg,
        border: colors.warningBorder,
        solidBg: colors.actionWarningBg,
      );
    case 'gym':
      return (
        softBg: colors.tealSoftBg,
        fg: colors.tealFg,
        border: colors.tealBorder,
        solidBg: colors.actionTealBg,
      );
    case 'music':
    case 'subscription':
    default:
      return (
        softBg: colors.primarySoftBg,
        fg: colors.primaryFg,
        border: colors.primaryBorder,
        solidBg: colors.actionPrimaryBg,
      );
  }
}

/// Elevated rounded section card matching Food & Travel form cards.
class SubscriptionSectionCard extends StatelessWidget {
  const new({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.child,
    this.trailing,
    this.padding = const EdgeInsets.all(AppSpacing.md),
    this.headerSpacing = AppSpacing.sm + 4,
    super.key,
  });

  final IconData icon;
  final Color iconColor;
  final String title;
  final Widget? trailing;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double headerSpacing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(icon, color: iconColor, size: 19),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                ?trailing,
              ],
            ),
            SizedBox(height: headerSpacing),
            child,
          ],
        ),
      ),
    );
  }
}

/// Colorful icon-above-label selector tile matching `TravelFeeControlsCard`.
class SubscriptionModeTile extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.selected,
    required this.activeBg,
    required this.inactiveBg,
    required this.inactiveBorder,
    required this.inactiveFg,
    required this.onTap,
    this.subtitle,
    this.minHeight = 58,
    super.key,
  });

  final String label;
  final String? subtitle;
  final IconData icon;
  final bool selected;
  final Color activeBg;
  final Color inactiveBg;
  final Color inactiveBorder;
  final Color inactiveFg;
  final VoidCallback onTap;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? AppColors.white : inactiveFg;

    return Semantics(
      button: true,
      selected: selected,
      label: subtitle == null ? label : '$label, $subtitle',
      child: Material(
        color: selected ? activeBg : inactiveBg,
        borderRadius: AppRadius.roundedMd,
        child: InkWell(
          onTap: () {
            unawaited(HapticFeedbackService.selection());
            onTap();
          },
          borderRadius: AppRadius.roundedMd,
          child: Container(
            constraints: BoxConstraints(minHeight: minHeight),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs + 4,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedMd,
              border: Border.all(
                color: selected ? activeBg : inactiveBorder,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 19, color: fg),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 1),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: selected
                            ? AppColors.white.withValues(alpha: 0.9)
                            : inactiveFg.withValues(alpha: 0.85),
                        fontSize: 10,
                        fontWeight: FontWeight.w600,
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

/// Compact rounded tonal status pill with optional leading icon.
class SubscriptionStatusPill extends StatelessWidget {
  const new({
    required this.label,
    required this.bg,
    required this.fg,
    this.icon,
    this.borderColor,
    super.key,
  });

  final String label;
  final Color bg;
  final Color fg;
  final IconData? icon;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: AppRadius.roundedFull,
        border: borderColor == null ? null : Border.all(color: borderColor!),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: fg,
              letterSpacing: 0.1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Sticky bottom bar mirroring `TravelTransitScreen` summary + primary CTA.
class SubscriptionStickyBottomBar extends StatelessWidget {
  const new({
    required this.statusIcon,
    required this.statusColor,
    required this.statusText,
    required this.buttonLabel,
    required this.buttonIcon,
    required this.onPressed,
    this.amountPaise,
    this.trailingBadgeText,
    this.isBusy = false,
    this.buttonColor,
    this.onDelete,
    this.deleteTooltip = 'Delete draft',
    super.key,
  });

  final IconData statusIcon;
  final Color statusColor;
  final String statusText;
  final int? amountPaise;
  final String? trailingBadgeText;
  final String buttonLabel;
  final IconData buttonIcon;
  final VoidCallback? onPressed;
  final bool isBusy;
  final Color? buttonColor;
  final VoidCallback? onDelete;
  final String deleteTooltip;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.border)),
        boxShadow: isDark ? null : AppShadows.floatingSurface,
      ),
      child: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: AppLayout.maxContentWidth,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppLayout.pageHorizontalPadding,
                AppSpacing.sm + 4,
                AppLayout.pageHorizontalPadding,
                AppSpacing.md,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(statusIcon, size: 16, color: statusColor),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                statusText,
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: statusColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.md),
                      if (amountPaise != null)
                        AnimatedPaiseCounter(
                          amountPaise: amountPaise! > 0 ? amountPaise! : 0,
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                            color: colors.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        )
                      else if (trailingBadgeText != null)
                        SubscriptionStatusPill(
                          label: trailingBadgeText!,
                          bg: colors.infoSoftBg,
                          fg: colors.infoFg,
                          borderColor: colors.infoBorder,
                          icon: Icons.document_scanner_rounded,
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: isBusy ? null : onPressed,
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(50),
                            backgroundColor:
                                buttonColor ?? colors.actionPrimaryBg,
                            foregroundColor: AppColors.white,
                            disabledBackgroundColor: colors.actionDisabledBg,
                            disabledForegroundColor: colors.actionDisabledFg,
                            shape: const RoundedRectangleBorder(
                              borderRadius: AppRadius.roundedLg,
                            ),
                          ),
                          icon: isBusy
                              ? SpliqoProgressIndicator.compact(
                                  size: 18,
                                  color: colors.actionDisabledFg,
                                )
                              : Icon(buttonIcon, size: 19),
                          label: Text(
                            buttonLabel,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ),
                      if (onDelete != null) ...[
                        const SizedBox(width: AppSpacing.sm),
                        Semantics(
                          button: true,
                          label: deleteTooltip,
                          child: Tooltip(
                            message: deleteTooltip,
                            child: Material(
                              color: isBusy
                                  ? colors.actionDisabledBg
                                  : colors.actionErrorBg,
                              borderRadius: AppRadius.roundedLg,
                              child: InkWell(
                                onTap: isBusy ? null : onDelete,
                                borderRadius: AppRadius.roundedLg,
                                child: SizedBox(
                                  width: 50,
                                  height: 50,
                                  child: Icon(
                                    Icons.delete_outline_rounded,
                                    color: isBusy
                                        ? colors.actionDisabledFg
                                        : AppColors.white,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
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
