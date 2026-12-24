import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';

/// Single rider row displaying avatar, status, live **Estimated** share,
/// **Full Ride** toggle, and modal **Boarded at → Dropped at** pickers.
class RideRiderRow extends StatelessWidget {
  const new({
    required this.participant,
    required this.stops,
    required this.segment,
    required this.estimatedSharePaise,
    required this.onToggleFullRide,
    required this.onBoardDropChanged,
    this.onShareInvite,
    this.onRemove,
    super.key,
  });

  final ParticipantModel participant;
  final List<DraftRideStop> stops;
  final DraftRiderSegment segment;
  final int estimatedSharePaise;
  final ValueChanged<bool> onToggleFullRide;
  final void Function(int boardIdx, int dropIdx) onBoardDropChanged;
  final VoidCallback? onShareInvite;
  final VoidCallback? onRemove;

  String _stopName(int idx) {
    if (idx < 0 || idx >= stops.length) {
      return 'Stop ${idx + 1}';
    }
    final label = stops[idx].label.trim();
    return label.isEmpty ? 'Stop ${idx + 1}' : label;
  }

  Future<void> _pickStop(
    BuildContext context, {
    required bool isBoarding,
  }) async {
    final maxIdx = stops.length - 1;
    final colors = AppSemanticColors.of(context);
    final theme = Theme.of(context);

    final selected = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (sheetCtx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: colors.dragHandle,
                      borderRadius: AppRadius.roundedFull,
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  isBoarding
                      ? '${AppStrings.rideBoardedAtLabel} (${participant.displayName})'
                      : '${AppStrings.rideDroppedAtLabel} (${participant.displayName})',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: isBoarding ? maxIdx : maxIdx,
                    separatorBuilder: (_, _) =>
                        Divider(height: 1, color: colors.border),
                    itemBuilder: (_, offset) {
                      final idx = isBoarding ? offset : offset + 1;
                      final current = isBoarding
                          ? segment.boardStopIndex
                          : segment.dropStopIndex;
                      final isSelected = idx == current && !segment.isFullRide;
                      return ListTile(
                        minTileHeight: 52,
                        leading: Icon(
                          isBoarding
                              ? Icons.trip_origin_rounded
                              : Icons.location_on_rounded,
                          color: isSelected
                              ? AppColors.oceanBlue
                              : colors.textMuted,
                        ),
                        title: Text(
                          _stopName(idx),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: isSelected
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: colors.textPrimary,
                          ),
                        ),
                        trailing: isSelected
                            ? Icon(
                                Icons.check_circle_rounded,
                                color: colors.successFg,
                              )
                            : null,
                        onTap: () => Navigator.of(sheetCtx).pop(idx),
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

    if (selected == null) {
      return;
    }
    if (isBoarding) {
      final nextDrop = segment.dropStopIndex <= selected
          ? (selected + 1).clamp(1, maxIdx)
          : segment.dropStopIndex;
      onBoardDropChanged(selected, nextDrop);
    } else {
      final nextBoard = segment.boardStopIndex >= selected
          ? (selected - 1).clamp(0, maxIdx - 1)
          : segment.boardStopIndex;
      onBoardDropChanged(nextBoard, selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isHost = participant.role == ParticipantRole.host;
    final hasMultiStops = stops.length >= 3;
    final isCovered = segment.hasAnyClaim || segment.isFullRide;

    return Container(
      padding: const EdgeInsets.all(AppSpacing.sm + 4),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withAlpha(90),
        borderRadius: AppRadius.roundedMd,
        border: Border.all(
          color: isCovered ? colors.primaryBorder : colors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ParticipantAvatar(
                seed: participant.avatarSeed,
                displayName: participant.displayName,
                isHost: isHost,
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      participant.displayName,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Wrap(
                      spacing: AppSpacing.xs,
                      runSpacing: 2,
                      children: [
                        if (isHost)
                          _BadgePill(
                            label: 'Host · You',
                            bg: colors.warningBadgeBg,
                            fg: colors.warningFg,
                          )
                        else if (participant.isPlaceholder)
                          _BadgePill(
                            label: 'Invite pending',
                            bg: colors.infoSoftBg,
                            fg: colors.infoFg,
                          )
                        else if (participant.isSelectionCompleted)
                          _BadgePill(
                            label: 'Done',
                            bg: colors.successBadgeBg,
                            fg: colors.successFg,
                          )
                        else
                          _BadgePill(
                            label: 'Joined',
                            bg: colors.surface,
                            fg: colors.textSecondary,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    CurrencyFormatter.formatPaise(estimatedSharePaise),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  Text(
                    AppStrings.estimatedTag,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.warningFg,
                      fontWeight: FontWeight.w700,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
              if (onShareInvite != null && participant.isPlaceholder)
                IconButton(
                  tooltip: 'Share invite link',
                  icon: Icon(
                    Icons.link_rounded,
                    size: 20,
                    color: colors.infoFg,
                  ),
                  onPressed: onShareInvite,
                ),
              if (onRemove != null && !isHost)
                IconButton(
                  tooltip: 'Remove rider',
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: colors.textMuted,
                  ),
                  onPressed: onRemove,
                ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.xs + 2,
            runSpacing: AppSpacing.xs + 2,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ChoiceChip(
                label: const Text(AppStrings.rideFullRideLabel),
                selected: segment.isFullRide,
                selectedColor: colors.primarySoftBg,
                labelStyle: theme.textTheme.labelSmall?.copyWith(
                  color: segment.isFullRide
                      ? colors.primaryFg
                      : colors.textSecondary,
                  fontWeight: FontWeight.w700,
                ),
                side: BorderSide(
                  color: segment.isFullRide
                      ? colors.primaryBorder
                      : colors.borderStrong,
                ),
                onSelected: (selected) => onToggleFullRide(selected),
              ),
              if (hasMultiStops) ...[
                _StopPickerChip(
                  prefix: 'From',
                  value: _stopName(
                    segment.isFullRide ? 0 : segment.boardStopIndex,
                  ),
                  onTap: () => _pickStop(context, isBoarding: true),
                ),
                Icon(
                  Icons.arrow_forward_rounded,
                  size: 14,
                  color: colors.textMuted,
                ),
                _StopPickerChip(
                  prefix: 'To',
                  value: _stopName(
                    segment.isFullRide
                        ? stops.length - 1
                        : segment.dropStopIndex,
                  ),
                  onTap: () => _pickStop(context, isBoarding: false),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _BadgePill extends StatelessWidget {
  const new({required this.label, required this.bg, required this.fg});

  final String label;
  final Color bg;
  final Color fg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(color: bg, borderRadius: AppRadius.roundedFull),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: fg, fontWeight: FontWeight.w700, fontSize: 10),
      ),
    );
  }
}

class _StopPickerChip extends StatelessWidget {
  const new({required this.prefix, required this.value, required this.onTap});

  final String prefix;
  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final theme = Theme.of(context);

    return Material(
      color: colors.surface,
      borderRadius: AppRadius.roundedFull,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedFull,
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: AppRadius.roundedFull,
            border: Border.all(color: colors.infoBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$prefix: ',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: colors.textMuted,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.infoFg,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.keyboard_arrow_down_rounded,
                size: 16,
                color: colors.infoFg,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
