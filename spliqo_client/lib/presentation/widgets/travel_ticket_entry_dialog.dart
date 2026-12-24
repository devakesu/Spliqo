import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';

/// Entry method dialog for Travel -> Bus / Metro / Train, mirroring [FoodBillEntryDialog].
class TravelTicketEntryDialog extends StatefulWidget {
  const new({this.showManualOption = true, super.key});

  final bool showManualOption;

  static Future<TravelEntryMode?> show(
    BuildContext context, {
    bool showManualOption = true,
  }) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return showGeneralDialog<TravelEntryMode>(
      context: context,
      barrierDismissible: true,
      barrierLabel: AppStrings.travelDialogCloseTooltip,
      barrierColor: AppColors.scrimDark,
      transitionDuration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 240),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(AppSpacing.md),
              child: TravelTicketEntryDialog(
                showManualOption: showManualOption,
              ),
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
  State<TravelTicketEntryDialog> createState() =>
      _TravelTicketEntryDialogState();
}

class _TravelTicketEntryDialogState extends State<TravelTicketEntryDialog> {
  bool _importExpanded = false;

  void _selectMode(TravelEntryMode mode) {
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
        _SubOptionTile(
          icon: Icons.photo_library_rounded,
          title: AppStrings.travelOptionImportGallery,
          hint: AppStrings.travelOptionImportGalleryHint,
          colors: colors,
          onTap: () => _selectMode(TravelEntryMode.galleryImages),
        ),
        const SizedBox(height: AppSpacing.sm),
        _SubOptionTile(
          icon: Icons.picture_as_pdf_rounded,
          title: AppStrings.travelOptionImportPdf,
          hint: AppStrings.travelOptionImportPdfHint,
          colors: colors,
          onTap: () => _selectMode(TravelEntryMode.pdfImport),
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
                          Icons.confirmation_number_rounded,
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
                              AppStrings.travelEntryTitle,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.xs),
                            Text(
                              AppStrings.travelEntrySubtitle,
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
                  _EntryCard(
                    icon: Icons.document_scanner_rounded,
                    iconBg: colors.infoSoftBg,
                    iconFg: colors.infoFg,
                    borderColor: colors.infoBorder,
                    title: AppStrings.travelOptionScanTitle,
                    subtitle: AppStrings.travelOptionScanSubtitle,
                    badgeLabel: AppStrings.foodOptionScanBadge,
                    trailing: Icon(
                      Icons.chevron_right_rounded,
                      color: colors.infoFg,
                      size: 22,
                    ),
                    onTap: () => _selectMode(TravelEntryMode.cameraScan),
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),
                  _EntryCard(
                    icon: Icons.upload_file_rounded,
                    iconBg: colors.primarySoftBg,
                    iconFg: colors.primaryFg,
                    borderColor: colors.primaryBorder,
                    title: AppStrings.travelOptionImportTitle,
                    subtitle: AppStrings.travelOptionImportSubtitle,
                    trailing: AnimatedRotation(
                      turns: _importExpanded ? 0.5 : 0,
                      duration: disableAnimations
                          ? Duration.zero
                          : const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.expand_more_rounded,
                        color: colors.primaryFg,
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
                  if (widget.showManualOption) ...[
                    const SizedBox(height: AppSpacing.sm + 4),
                    _EntryCard(
                      icon: Icons.edit_note_rounded,
                      iconBg: colors.surfaceVariant,
                      iconFg: colors.textSecondary,
                      borderColor: colors.border,
                      title: AppStrings.travelOptionManualTitle,
                      subtitle: AppStrings.travelOptionManualSubtitle,
                      trailing: Icon(
                        Icons.chevron_right_rounded,
                        color: colors.textMuted,
                        size: 22,
                      ),
                      onTap: () => _selectMode(TravelEntryMode.manual),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EntryCard extends StatelessWidget {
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
    this.expandedContent,
  });

  final IconData icon;
  final Color iconBg;
  final Color iconFg;
  final Color borderColor;
  final String title;
  final String subtitle;
  final String? badgeLabel;
  final Widget trailing;
  final VoidCallback onTap;
  final Widget? expandedContent;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Material(
      color: colors.surface,
      borderRadius: AppRadius.roundedLg,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedLg,
        child: Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedLg,
            border: Border.all(color: borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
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
                                color: colors.textPrimary,
                              ),
                            ),
                            if (badgeLabel != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: iconBg,
                                  borderRadius: AppRadius.roundedFull,
                                ),
                                child: Text(
                                  badgeLabel!,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: iconFg,
                                    fontWeight: FontWeight.w800,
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
                  trailing,
                ],
              ),
              ?expandedContent,
            ],
          ),
        ),
      ),
    );
  }
}

class _SubOptionTile extends StatelessWidget {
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
      color: colors.surfaceVariant.withAlpha(140),
      borderRadius: AppRadius.roundedMd,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: Container(
          constraints: const BoxConstraints(minHeight: 52),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md - 2,
            vertical: AppSpacing.sm + 2,
          ),
          child: Row(
            children: [
              Icon(icon, color: colors.primaryFg, size: 20),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    Text(
                      hint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.arrow_forward_rounded,
                color: colors.textMuted,
                size: 18,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
