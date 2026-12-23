import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';

/// Unnamed mixed-fare bucket card (e.g., `₹30.00 Ticket · 2/3 assigned`).
///
/// - Tap a participant chip to toggle assignment in this bucket.
/// - Long-press a participant chip to add another ticket (`×2`, covering a guest).
/// - Locks participants assigned to another bucket unless [allowMultiPerPerson] is enabled.
class TravelFareBucketCard extends StatelessWidget {
  const new({
    required this.bucket,
    required this.participants,
    required this.assignedInOtherBuckets,
    required this.allowMultiPerPerson,
    required this.onTapParticipant,
    required this.onLongPressParticipant,
    required this.onAddCount,
    required this.onRemoveCount,
    required this.onShareOpenSlot,
    super.key,
  });

  final FareBucketGroup bucket;
  final List<ParticipantModel> participants;
  final Set<String> assignedInOtherBuckets;
  final bool allowMultiPerPerson;
  final ValueChanged<String> onTapParticipant;
  final ValueChanged<String> onLongPressParticipant;
  final VoidCallback onAddCount;
  final VoidCallback onRemoveCount;
  final VoidCallback onShareOpenSlot;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final counts = bucket.countsByParticipant;
    final isComplete = bucket.isComplete;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(
          color: isComplete ? colors.primaryBorder : colors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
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
                          '${CurrencyFormatter.formatPaise(bucket.farePaise)} Ticket',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: isComplete
                                ? colors.primarySoftBg
                                : colors.warningSoftBg,
                            borderRadius: AppRadius.roundedFull,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isComplete) ...[
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 13,
                                  color: colors.primaryFg,
                                ),
                                const SizedBox(width: 3),
                              ],
                              Text(
                                '${bucket.assignedCount} / ${bucket.totalCount} assigned',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: isComplete
                                      ? colors.primaryFg
                                      : colors.warningFg,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Subtotal: ${CurrencyFormatter.formatPaise(bucket.farePaise * bucket.totalCount)}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textSecondary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Remove one ticket from bucket',
                    onPressed: onRemoveCount,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: colors.textSecondary,
                    ),
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                  ),
                  Text(
                    '${bucket.totalCount}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Add one ticket to bucket',
                    onPressed: onAddCount,
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: colors.infoFg,
                    ),
                    icon: const Icon(Icons.add_circle_outline_rounded),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: [
              for (final p in participants)
                _BucketParticipantChip(
                  participant: p,
                  assignedCount: counts[p.id] ?? 0,
                  isLockedInOther:
                      !allowMultiPerPerson &&
                      assignedInOtherBuckets.contains(p.id) &&
                      (counts[p.id] ?? 0) == 0,
                  onTap: () {
                    unawaited(HapticFeedbackService.selection());
                    onTapParticipant(p.id);
                  },
                  onLongPress: () {
                    unawaited(HapticFeedbackService.lightImpact());
                    onLongPressParticipant(p.id);
                  },
                ),
            ],
          ),
          if (!isComplete && bucket.firstOpenSlot != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onShareOpenSlot,
                style: TextButton.styleFrom(
                  minimumSize: const Size(48, 40),
                  foregroundColor: colors.infoFg,
                ),
                icon: const Icon(Icons.link_rounded, size: 18),
                label: const Text(AppStrings.travelSlotInviteTooltip),
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
          Text(
            'Tap to assign · Long-press a chip to cover ×2 tickets',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textMuted,
              fontSize: 11.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _BucketParticipantChip extends StatelessWidget {
  const new({
    required this.participant,
    required this.assignedCount,
    required this.isLockedInOther,
    required this.onTap,
    required this.onLongPress,
  });

  final ParticipantModel participant;
  final int assignedCount;
  final bool isLockedInOther;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isAssigned = assignedCount > 0;

    final bgColor = isAssigned
        ? colors.infoFg
        : (isLockedInOther ? colors.surfaceVariant : colors.surface);
    final borderColor = isAssigned
        ? colors.infoFg
        : (isLockedInOther ? colors.border : colors.borderStrong);
    final fgColor = isAssigned
        ? AppColors.white
        : (isLockedInOther ? colors.textMuted : colors.textPrimary);

    return Semantics(
      button: true,
      selected: isAssigned,
      enabled: !isLockedInOther,
      label: isAssigned
          ? '${participant.displayName}, assigned $assignedCount'
          : (isLockedInOther
                ? '${participant.displayName}, assigned to another fare'
                : 'Assign ${participant.displayName}'),
      child: Material(
        color: bgColor,
        borderRadius: AppRadius.roundedFull,
        child: InkWell(
          onTap: isLockedInOther ? null : onTap,
          onLongPress: isLockedInOther ? null : onLongPress,
          borderRadius: AppRadius.roundedFull,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 2,
              vertical: AppSpacing.xs + 2,
            ),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedFull,
              border: Border.all(color: borderColor),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ParticipantAvatar(
                  seed: participant.avatarSeed,
                  displayName: participant.displayName,
                  isHost: participant.role == ParticipantRole.host,
                  radius: 12,
                ),
                const SizedBox(width: AppSpacing.xs + 2),
                Text(
                  participant.displayName,
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: fgColor,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (assignedCount > 1) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.white.withAlpha(56),
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: Text(
                      '×$assignedCount',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ] else if (isLockedInOther) ...[
                  const SizedBox(width: AppSpacing.xs),
                  Icon(Icons.lock_rounded, size: 13, color: colors.textMuted),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
