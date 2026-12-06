import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/presentation/widgets/animated_paise_counter.dart';

/// Sticky bottom footer displaying the running provisional share adhering to Section 15.3:
/// - Prominently labeled "YOUR CURRENT ESTIMATED SHARE"
/// - Informative copy "Subject to change as other participants complete their selections."
/// - "Done Selecting" primary CTA button.
class EstimatedShareFooter extends StatelessWidget {
  const new({
    required this.estimatedSharePaise,
    required this.isCompleted,
    required this.onDoneSelecting,
    this.isLoading = false,
    super.key,
  });

  final int estimatedSharePaise;
  final bool isCompleted;
  final VoidCallback onDoneSelecting;
  final bool isLoading;

  void _handleDoneSelecting() {
    unawaited(HapticFeedbackService.impact());
    onDoneSelecting();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        boxShadow: const [
          BoxShadow(
            color: AppColors.shadowSoft,
            blurRadius: 10,
            offset: Offset(0, -4),
          ),
        ],
        border: Border(
          top: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              'YOUR CURRENT ESTIMATED SHARE',
                              style: theme.textTheme.labelMedium?.copyWith(
                                letterSpacing: 0.8,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: colors.warningBadgeBg,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'Estimated',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.warningFg,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      AnimatedPaiseCounter(
                        amountPaise: estimatedSharePaise,
                        style: theme.textTheme.headlineMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                if (!isCompleted)
                  ElevatedButton.icon(
                    onPressed: isLoading ? null : _handleDoneSelecting,
                    icon: isLoading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.check_circle_outline),
                    label: const Text('Done Selecting'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      backgroundColor: theme.colorScheme.primary,
                      foregroundColor: theme.colorScheme.onPrimary,
                    ),
                  )
                else
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: colors.successSoftBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: colors.successBorder),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.lock, size: 16, color: colors.successFg),
                        const SizedBox(width: 6),
                        Text(
                          'Selection Completed',
                          style: TextStyle(
                            color: colors.successFg,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              isCompleted
                  ? 'Your selections are locked. Share updates live as others finish.'
                  : 'Subject to change as other participants complete their selections.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
