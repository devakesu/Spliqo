import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Playful, truthful AI receipt scanning view displayed while Gemini Vision
/// extracts dishes/GST and FastAPI persists the draft session.
class ReceiptScanningView extends StatefulWidget {
  const new({
    required this.stageIndex,
    required this.onEnterManually,
    this.previewImageBytes,
    this.pageCount = 1,
    this.isPdf = false,
    this.fileName,
    super.key,
  });

  /// 0 = Preparing bill, 1 = Reading dishes & GST, 2 = Saving your draft.
  final int stageIndex;
  final VoidCallback onEnterManually;
  final Uint8List? previewImageBytes;
  final int pageCount;
  final bool isPdf;
  final String? fileName;

  @override
  State<ReceiptScanningView> createState() => _ReceiptScanningViewState();
}

class _ReceiptScanningViewState extends State<ReceiptScanningView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scanController;

  @override
  void initState() {
    super.initState();
    _scanController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (disableAnimations) {
      _scanController
        ..stop()
        ..value = 0.5;
    } else if (!_scanController.isAnimating) {
      _scanController.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _scanController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    const stages = [
      AppStrings.scanningStagePrepare,
      AppStrings.scanningStageParse,
      AppStrings.scanningStageSave,
    ];

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Framed bill preview with animated scan beam
              Center(
                child: _buildScannerPreview(
                  theme: theme,
                  colors: colors,
                  isDark: isDark,
                  disableAnimations: disableAnimations,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              Text(
                AppStrings.scanningTitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  color: colors.textPrimary,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                AppStrings.scanningSubtitle,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.textSecondary,
                ),
              ),
              const SizedBox(height: AppSpacing.lg),

              // Truthful progress stage checklist
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: AppRadius.roundedLg,
                  border: Border.all(color: colors.border),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  child: Column(
                    children: [
                      for (var i = 0; i < stages.length; i++) ...[
                        if (i > 0) const SizedBox(height: AppSpacing.sm + 2),
                        _StageRow(
                          label: stages[i],
                          isDone: i < widget.stageIndex,
                          isActive: i == widget.stageIndex,
                          colors: colors,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),

              // Subtle skeleton placeholder rows for incoming dishes
              _SkeletonDishRow(colors: colors),
              const SizedBox(height: AppSpacing.sm),
              _SkeletonDishRow(colors: colors, short: true),
              const SizedBox(height: AppSpacing.lg),

              Center(
                child: TextButton.icon(
                  onPressed: widget.onEnterManually,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: colors.textSecondary,
                  ),
                  icon: const Icon(Icons.edit_note_rounded, size: 20),
                  label: const Text(AppStrings.scanningManualFallback),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScannerPreview({
    required ThemeData theme,
    required AppSemanticColors colors,
    required bool isDark,
    required bool disableAnimations,
  }) {
    final badgeText = widget.isPdf
        ? AppStrings.scanningPdfBadge
        : widget.pageCount == 1
        ? AppStrings.scanningPagesBadgeSingular
        : '${widget.pageCount} pages';

    return Container(
      width: 196,
      height: 236,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.primaryBorder, width: 1.5),
        boxShadow: isDark ? null : AppShadows.floatingSurface,
      ),
      child: ClipRRect(
        borderRadius: AppRadius.roundedLg,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.isPdf)
              Container(
                color: colors.infoSoftBg,
                padding: const EdgeInsets.all(AppSpacing.md),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: const BoxDecoration(
                        gradient: AppGradients.secondaryOcean,
                        borderRadius: AppRadius.roundedMd,
                      ),
                      child: const Icon(
                        Icons.picture_as_pdf_rounded,
                        color: AppColors.white,
                        size: 32,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm + 4),
                    Text(
                      widget.fileName ?? AppStrings.scanningPdfBadge,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: colors.infoFg,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              )
            else if (widget.previewImageBytes != null)
              Image.memory(
                widget.previewImageBytes!,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) => ColoredBox(
                  color: colors.secondarySoftBg,
                  child: Icon(
                    Icons.receipt_long_rounded,
                    size: 56,
                    color: colors.secondaryFg,
                  ),
                ),
              )
            else
              ColoredBox(
                color: colors.secondarySoftBg,
                child: Icon(
                  Icons.receipt_long_rounded,
                  size: 56,
                  color: colors.secondaryFg,
                ),
              ),

            // Animated horizontal scan beam
            AnimatedBuilder(
              animation: _scanController,
              builder: (context, _) {
                final t = disableAnimations ? 0.45 : _scanController.value;
                return Align(
                  alignment: Alignment(0, (t * 1.8) - 0.9),
                  child: Container(
                    height: 3,
                    margin: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.xs,
                    ),
                    decoration: const BoxDecoration(
                      color: AppColors.brandPrimaryLight,
                      borderRadius: AppRadius.roundedFull,
                    ),
                  ),
                );
              },
            ),

            // Corner scanner brackets
            Positioned(
              top: AppSpacing.sm,
              right: AppSpacing.sm,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.surface.withValues(alpha: 0.92),
                  borderRadius: AppRadius.roundedFull,
                  border: Border.all(color: colors.border),
                ),
                child: Text(
                  badgeText,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StageRow extends StatelessWidget {
  const new({
    required this.label,
    required this.isDone,
    required this.isActive,
    required this.colors,
  });

  final String label;
  final bool isDone;
  final bool isActive;
  final AppSemanticColors colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final fg = isDone
        ? colors.successFg
        : isActive
        ? colors.textPrimary
        : colors.textMuted;

    final statusIcon = isDone
        ? Icon(
            Icons.check_circle_rounded,
            key: const ValueKey('stage_done'),
            size: 20,
            color: colors.successFg,
          )
        : isActive
        ? SpliqoProgressIndicator.compact(
            key: const ValueKey('stage_active'),
            size: 20,
            color: colors.primaryFg,
          )
        : Icon(
            Icons.radio_button_unchecked_rounded,
            key: const ValueKey('stage_pending'),
            size: 20,
            color: colors.textMuted,
          );

    return Row(
      children: [
        AnimatedSwitcher(
          duration: disableAnimations
              ? Duration.zero
              : const Duration(milliseconds: 200),
          transitionBuilder: (child, anim) => ScaleTransition(
            scale: anim,
            child: FadeTransition(opacity: anim, child: child),
          ),
          child: statusIcon,
        ),
        const SizedBox(width: AppSpacing.sm + 4),
        Expanded(
          child: Text(
            label,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: fg,
              fontWeight: isActive || isDone
                  ? FontWeight.w700
                  : FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

class _SkeletonDishRow extends StatelessWidget {
  const new({required this.colors, this.short = false});

  final AppSemanticColors colors;
  final bool short;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm + 4,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.55),
        borderRadius: AppRadius.roundedMd,
      ),
      child: Row(
        children: [
          Container(
            width: short ? 110 : 156,
            height: 12,
            decoration: BoxDecoration(
              color: colors.borderStrong.withValues(alpha: 0.55),
              borderRadius: AppRadius.roundedFull,
            ),
          ),
          const Spacer(),
          Container(
            width: 58,
            height: 12,
            decoration: BoxDecoration(
              color: colors.borderStrong.withValues(alpha: 0.55),
              borderRadius: AppRadius.roundedFull,
            ),
          ),
        ],
      ),
    );
  }
}
