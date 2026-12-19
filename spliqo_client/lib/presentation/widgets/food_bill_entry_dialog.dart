import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';

/// Polished, playful dialog triggered from the Food category tile on Home.
///
/// Offers three clear paths without stacking modals:
/// 1. Scan Receipt (native multi-page document scanner)
/// 2. Import Bill (inline animated expansion for Gallery image or PDF)
/// 3. Enter Items Manually
class FoodBillEntryDialog extends StatefulWidget {
  const new({super.key});

  static Future<FoodBillEntryMode?> show(BuildContext context) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return showGeneralDialog<FoodBillEntryMode>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppStrings.foodDialogCloseTooltip,
      barrierColor: AppColors.scrimDark,
      transitionDuration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 240),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return const SafeArea(
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.md),
              child: FoodBillEntryDialog(),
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
  State<FoodBillEntryDialog> createState() => _FoodBillEntryDialogState();
}

class _FoodBillEntryDialogState extends State<FoodBillEntryDialog> {
  bool _importExpanded = false;

  void _selectMode(FoodBillEntryMode mode) {
    unawaited(HapticFeedbackService.selection());
    Navigator.of(context).pop(mode);
  }

  void _toggleImport() {
    unawaited(HapticFeedbackService.lightImpact());
    setState(() => _importExpanded = !_importExpanded);
  }

  Widget _buildImportSubOptions(AppSemanticColors colors) {
    return Column(
      children: [
        Divider(height: 1, color: colors.border),
        const SizedBox(height: AppSpacing.sm + 2),
        _ImportSubOptionTile(
          icon: Icons.photo_library_rounded,
          title: AppStrings.foodOptionImportGallery,
          hint: AppStrings.foodOptionImportGalleryHint,
          colors: colors,
          onTap: () => _selectMode(FoodBillEntryMode.galleryImage),
        ),
        const SizedBox(height: AppSpacing.sm),
        _ImportSubOptionTile(
          icon: Icons.picture_as_pdf_rounded,
          title: AppStrings.foodOptionImportPdf,
          hint: AppStrings.foodOptionImportPdfHint,
          colors: colors,
          onTap: () => _selectMode(FoodBillEntryMode.pdfImport),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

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
                  // Header row with Terracotta dining badge and close button
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: const BoxDecoration(
                          gradient: AppGradients.categoryFood,
                          borderRadius: AppRadius.roundedMd,
                        ),
                        child: const Icon(
                          Icons.restaurant_rounded,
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
                              AppStrings.foodDialogTitle,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              AppStrings.foodDialogSubtitle,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: AppStrings.foodDialogCloseTooltip,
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

                  // Option 1: Scan Receipt (Primary / Recommended)
                  _DialogOptionCard(
                    icon: Icons.document_scanner_rounded,
                    iconBg: colors.secondarySoftBg,
                    iconFg: colors.secondaryFg,
                    borderColor: colors.secondaryBorder,
                    title: AppStrings.foodOptionScanTitle,
                    subtitle: AppStrings.foodOptionScanSubtitle,
                    badgeLabel: AppStrings.foodOptionScanBadge,
                    badgeBg: colors.secondarySoftBg,
                    badgeFg: colors.secondaryFg,
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: colors.secondaryFg,
                      size: 22,
                    ),
                    onTap: () => _selectMode(FoodBillEntryMode.cameraScan),
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),

                  // Option 2: Import Bill (inline animated expansion)
                  _DialogOptionCard(
                    icon: Icons.upload_file_rounded,
                    iconBg: colors.infoSoftBg,
                    iconFg: colors.infoFg,
                    borderColor: _importExpanded
                        ? colors.infoBorder
                        : colors.border,
                    title: AppStrings.foodOptionImportTitle,
                    subtitle: AppStrings.foodOptionImportSubtitle,
                    trailing: AnimatedRotation(
                      turns: _importExpanded ? 0.5 : 0,
                      duration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.expand_more_rounded,
                        color: colors.infoFg,
                        size: 24,
                      ),
                    ),
                    onTap: _toggleImport,
                    expandedContent: disableAnimations
                        ? (_importExpanded
                              ? Padding(
                                  padding: const EdgeInsets.only(
                                    top: AppSpacing.sm + 4,
                                  ),
                                  child: _buildImportSubOptions(colors),
                                )
                              : const SizedBox.shrink())
                        : AnimatedSize(
                            duration: const Duration(milliseconds: 220),
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topCenter,
                            child: _importExpanded
                                ? Padding(
                                    padding: const EdgeInsets.only(
                                      top: AppSpacing.sm + 4,
                                    ),
                                    child: _buildImportSubOptions(colors),
                                  )
                                : const SizedBox.shrink(),
                          ),
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),

                  // Option 3: Enter Items Manually
                  _DialogOptionCard(
                    icon: Icons.edit_note_rounded,
                    iconBg: colors.primarySoftBg,
                    iconFg: colors.primaryFg,
                    borderColor: colors.border,
                    title: AppStrings.foodOptionManualTitle,
                    subtitle: AppStrings.foodOptionManualSubtitle,
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: colors.primaryFg,
                      size: 22,
                    ),
                    onTap: () => _selectMode(FoodBillEntryMode.manual),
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

class _DialogOptionCard extends StatefulWidget {
  const new({
    required this.icon,
    required this.iconBg,
    required this.iconFg,
    required this.borderColor,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
    this.badgeLabel,
    this.badgeBg,
    this.badgeFg,
    this.expandedContent,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final Color borderColor;
  final String title;
  final String subtitle;
  final String? badgeLabel;
  final Color? badgeBg;
  final Color? badgeFg;
  final Widget trailing;
  final VoidCallback onTap;
  final Widget? expandedContent;

  @override
  State<_DialogOptionCard> createState() => _DialogOptionCardState();
}

class _DialogOptionCardState extends State<_DialogOptionCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return AnimatedScale(
      scale: (_pressed && !disableAnimations) ? 0.985 : 1,
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOutCubic,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surfaceVariant.withValues(alpha: 0.45),
          borderRadius: AppRadius.roundedLg,
          border: Border.all(color: widget.borderColor, width: 1.2),
        ),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.sm + 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: Colors.transparent,
                borderRadius: AppRadius.roundedMd,
                child: InkWell(
                  borderRadius: AppRadius.roundedMd,
                  onHighlightChanged: (value) {
                    if (_pressed != value) {
                      setState(() => _pressed = value);
                    }
                  },
                  onTap: widget.onTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.xs,
                        vertical: AppSpacing.xs,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: widget.iconBg,
                              borderRadius: AppRadius.roundedMd,
                            ),
                            child: Icon(
                              widget.icon,
                              color: widget.iconFg,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: AppSpacing.sm + 4),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  spacing: AppSpacing.sm,
                                  runSpacing: AppSpacing.xs,
                                  children: [
                                    Text(
                                      widget.title,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            color: colors.textPrimary,
                                          ),
                                    ),
                                    if (widget.badgeLabel != null)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: AppSpacing.sm,
                                          vertical: AppSpacing.xxs,
                                        ),
                                        decoration: BoxDecoration(
                                          color: widget.badgeBg,
                                          borderRadius: AppRadius.roundedFull,
                                        ),
                                        child: Text(
                                          widget.badgeLabel!,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                                color: widget.badgeFg,
                                                fontWeight: FontWeight.w700,
                                                letterSpacing: 0.2,
                                              ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: AppSpacing.xxs),
                                Text(
                                  widget.subtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: colors.textSecondary,
                                    height: 1.3,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: AppSpacing.xs),
                          widget.trailing,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (widget.expandedContent != null) widget.expandedContent!,
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportSubOptionTile extends StatelessWidget {
  const new({
    required this.icon,
    required this.title,
    required this.hint,
    required this.colors,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String hint;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedMd,
        side: BorderSide(color: colors.border),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 50),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 4,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(icon, color: colors.infoFg, size: 20),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textPrimary,
                        ),
                      ),
                      Text(
                        hint,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  color: colors.textMuted,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
