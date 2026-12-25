import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';

/// Displays an aesthetic timeline bottom sheet for picking a rider's
/// **Boarded at** or **Dropped at** stop.
Future<int?> showRideStopPickerSheet(
  BuildContext context, {
  required bool isBoarding,
  required List<String> stopLabels,
  required int selectedIndex,
  String? riderName,
}) {
  final colors = AppSemanticColors.of(context);
  final totalStops = stopLabels.length;
  final startIdx = isBoarding ? 0 : 1;
  final itemCount = (totalStops - 1).clamp(0, totalStops);

  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    backgroundColor: colors.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
    ),
    builder: (sheetCtx) {
      final theme = Theme.of(sheetCtx);
      final sheetColors = AppSemanticColors.of(sheetCtx);
      final accentFg = isBoarding
          ? AppColors.brandPrimary
          : AppColors.terracotta;
      final accentTextFg = isBoarding
          ? sheetColors.primaryFg
          : sheetColors.secondaryFg;
      final accentSoftBg = isBoarding
          ? sheetColors.primarySoftBg
          : sheetColors.secondarySoftBg;
      final accentBorder = isBoarding
          ? sheetColors.primaryBorder
          : sheetColors.secondaryBorder;
      final maxListHeight = MediaQuery.sizeOf(sheetCtx).height * 0.55;

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.sm + 2,
            AppSpacing.md,
            AppSpacing.md,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: sheetColors.dragHandle,
                    borderRadius: AppRadius.roundedFull,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: accentSoftBg,
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(color: accentBorder),
                    ),
                    child: Icon(
                      isBoarding
                          ? Icons.trip_origin_rounded
                          : Icons.location_on_rounded,
                      color: accentTextFg,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          isBoarding
                              ? AppStrings.rideBoardedAtLabel
                              : AppStrings.rideDroppedAtLabel,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            color: sheetColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          riderName != null && riderName.trim().isNotEmpty
                              ? (isBoarding
                                    ? 'Where ${riderName.trim()} got on'
                                    : 'Where ${riderName.trim()} got off')
                              : (isBoarding
                                    ? 'Choose the stop where you got on'
                                    : 'Choose the stop where you got off'),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: sheetColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: AppStrings.foodDialogCloseTooltip,
                    onPressed: () => Navigator.of(sheetCtx).pop(),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(44, 44),
                      foregroundColor: sheetColors.textMuted,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 22),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxListHeight),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: itemCount,
                  separatorBuilder: (_, _) =>
                      const SizedBox(height: AppSpacing.xs + 2),
                  itemBuilder: (_, offset) {
                    final idx = startIdx + offset;
                    final isSelected = idx == selectedIndex;
                    final isFirstStop = idx == 0;
                    final isLastStop = idx == totalStops - 1;
                    final rawLabel = stopLabels[idx].trim();
                    final label = rawLabel.isEmpty
                        ? 'Stop ${idx + 1}'
                        : rawLabel;
                    final roleCaption = isFirstStop
                        ? 'Pickup point'
                        : (isLastStop
                              ? 'Final destination'
                              : 'Stop ${idx + 1}');
                    final dotColor = isFirstStop
                        ? AppColors.brandPrimary
                        : (isLastStop
                              ? AppColors.terracotta
                              : AppColors.oceanBlue);

                    return Material(
                      color: isSelected
                          ? accentSoftBg
                          : sheetColors.surfaceVariant.withAlpha(80),
                      borderRadius: AppRadius.roundedMd,
                      child: InkWell(
                        key: ValueKey('ride_stop_picker_option_$idx'),
                        borderRadius: AppRadius.roundedMd,
                        onTap: () => Navigator.of(sheetCtx).pop(idx),
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 60),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 4,
                            vertical: AppSpacing.sm + 2,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: AppRadius.roundedMd,
                            border: Border.all(
                              color: isSelected ? accentFg : sheetColors.border,
                              width: isSelected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 26,
                                child: Center(
                                  child: isLastStop
                                      ? Icon(
                                          Icons.location_on_rounded,
                                          size: 20,
                                          color: dotColor,
                                        )
                                      : Container(
                                          width: isFirstStop ? 13 : 11,
                                          height: isFirstStop ? 13 : 11,
                                          decoration: BoxDecoration(
                                            color: dotColor,
                                            shape: BoxShape.circle,
                                            border: isSelected
                                                ? Border.all(
                                                    color: sheetColors.surface,
                                                    width: 2,
                                                  )
                                                : null,
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm + 2),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      label,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: isSelected
                                                ? FontWeight.w800
                                                : FontWeight.w700,
                                            color: sheetColors.textPrimary,
                                          ),
                                    ),
                                    const SizedBox(height: 1),
                                    Text(
                                      roleCaption,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: isSelected
                                                ? accentTextFg
                                                : sheetColors.textMuted,
                                            fontWeight: isSelected
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              if (isSelected)
                                Icon(
                                  Icons.check_circle_rounded,
                                  color: accentFg,
                                  size: 22,
                                )
                              else
                                Icon(
                                  Icons.radio_button_unchecked_rounded,
                                  color: sheetColors.borderStrong,
                                  size: 20,
                                ),
                            ],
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
