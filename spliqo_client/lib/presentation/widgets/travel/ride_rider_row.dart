import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ride_models.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/travel/ride_stop_picker_sheet.dart';

/// Compact rider row displaying avatar, status, live **Estimated** share,
/// **Full Ride** badge, inline invite link pill, and a single-row
/// **From → To** route selector bar.
class RideRiderRow extends StatelessWidget {
  const new({
    required this.participant,
    required this.stops,
    required this.segment,
    required this.estimatedSharePaise,
    required this.onBoardDropChanged,
    this.onShareInvite,
    this.onRemove,
    super.key,
  });

  final ParticipantModel participant;
  final List<DraftRideStop> stops;
  final DraftRiderSegment segment;
  final int estimatedSharePaise;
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
    final current = segment.isFullRide
        ? (isBoarding ? 0 : maxIdx)
        : (isBoarding ? segment.boardStopIndex : segment.dropStopIndex);
    final selected = await showRideStopPickerSheet(
      context,
      isBoarding: isBoarding,
      stopLabels: [for (var i = 0; i < stops.length; i++) _stopName(i)],
      selectedIndex: current,
      riderName: participant.displayName,
    );

    if (selected == null) {
      return;
    }
    if (isBoarding) {
      final baseDrop = segment.isFullRide ? maxIdx : segment.dropStopIndex;
      final nextDrop = baseDrop <= selected
          ? (selected + 1).clamp(1, maxIdx)
          : baseDrop;
      onBoardDropChanged(selected, nextDrop);
    } else {
      final baseBoard = segment.isFullRide ? 0 : segment.boardStopIndex;
      final nextBoard = baseBoard >= selected
          ? (selected - 1).clamp(0, maxIdx - 1)
          : baseBoard;
      onBoardDropChanged(nextBoard, selected);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isHost = participant.role == ParticipantRole.host;
    final hasMultiStops = stops.length >= 3;
    final maxIdx = (stops.length - 1).clamp(1, stops.length);
    final isFullSelected =
        segment.isFullRide ||
        (segment.boardStopIndex == 0 && segment.dropStopIndex >= maxIdx);
    final isCovered = segment.hasAnyClaim || isFullSelected;
    final fromIdx = isFullSelected ? 0 : segment.boardStopIndex;
    final toIdx = isFullSelected ? stops.length - 1 : segment.dropStopIndex;

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 2,
        vertical: AppSpacing.sm,
      ),
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withAlpha(80),
        borderRadius: AppRadius.roundedMd,
        border: Border.all(
          color: isCovered ? colors.primaryBorder : colors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Row 1: Avatar + Name + Share Amount + optional Remove
          Row(
            children: [
              ParticipantAvatar(
                seed: participant.avatarSeed,
                displayName: participant.displayName,
                isHost: isHost,
                radius: 15,
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  participant.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.xs + 2),
              Text(
                CurrencyFormatter.formatPaise(estimatedSharePaise),
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
              if (onRemove != null && !isHost) ...[
                const SizedBox(width: 2),
                Semantics(
                  button: true,
                  label: 'Remove rider',
                  child: Tooltip(
                    message: 'Remove rider',
                    child: InkWell(
                      borderRadius: AppRadius.roundedFull,
                      onTap: onRemove,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: colors.textMuted,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          // Row 2: Status + Share pill (left) · Full Ride + Estimated (right)
          Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 5,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (isHost)
                      _BadgePill(
                        label: 'Host · You',
                        bg: colors.warningBadgeBg,
                        fg: colors.warningFg,
                      )
                    else if (participant.isPlaceholder)
                      _BadgePill(
                        label: 'Pending',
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
                    if (onShareInvite != null && participant.isPlaceholder)
                      Material(
                        color: colors.surface,
                        borderRadius: AppRadius.roundedFull,
                        child: InkWell(
                          onTap: onShareInvite,
                          borderRadius: AppRadius.roundedFull,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: AppRadius.roundedFull,
                              border: Border.all(color: colors.infoBorder),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.link_rounded,
                                  size: 12,
                                  color: colors.infoFg,
                                ),
                                const SizedBox(width: 3),
                                Text(
                                  'Invite',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.infoFg,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isFullSelected) ...[
                    _BadgePill(
                      label: AppStrings.rideFullRideLabel,
                      bg: colors.primarySoftBg,
                      fg: colors.primaryFg,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    AppStrings.estimatedTag,
                    maxLines: 1,
                    softWrap: false,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.warningFg,
                      fontWeight: FontWeight.w700,
                      fontSize: 10,
                    ),
                  ),
                ],
              ),
            ],
          ),
          // Row 3: Unified From → To route bar (natural widths, zero clipping)
          if (hasMultiStops) ...[
            const SizedBox(height: AppSpacing.sm),
            _AdaptiveRouteBar(
              fromLabel: _stopName(fromIdx),
              toLabel: _stopName(toIdx),
              onTapFrom: () => _pickStop(context, isBoarding: true),
              onTapTo: () => _pickStop(context, isBoarding: false),
            ),
          ],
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
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: bg, borderRadius: AppRadius.roundedFull),
      child: Text(
        label,
        maxLines: 1,
        softWrap: false,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: fg, fontWeight: FontWeight.w700, fontSize: 10),
      ),
    );
  }
}

class _AdaptiveRouteBar extends StatelessWidget {
  const new({
    required this.fromLabel,
    required this.toLabel,
    required this.onTapFrom,
    required this.onTapTo,
  });

  final String fromLabel;
  final String toLabel;
  final VoidCallback onTapFrom;
  final VoidCallback onTapTo;

  double _measureTextWidth(BuildContext context, String text, TextStyle style) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      maxLines: 1,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    return painter.width;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final theme = Theme.of(context);
    final textStyle = (theme.textTheme.labelSmall ?? const TextStyle())
        .copyWith(
          color: colors.infoFg,
          fontWeight: FontWeight.w700,
          fontSize: 11,
        );

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedSm,
        border: Border.all(color: colors.infoBorder),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Per-segment chrome: hPad(8+8) + dot(7) + gap(5) + gap(2) + chevron(15) + safety(2)
          const segmentChrome = 47.0;
          const arrowWidth = 17.0;
          final fromNeeded =
              _measureTextWidth(context, fromLabel, textStyle) + segmentChrome;
          final toNeeded =
              _measureTextWidth(context, toLabel, textStyle) + segmentChrome;
          final fitsSingleRow =
              fromNeeded + toNeeded + arrowWidth <= constraints.maxWidth;

          if (fitsSingleRow) {
            return SizedBox(
              height: 36,
              child: Row(
                children: [
                  _RouteSegmentTap(
                    dotColor: AppColors.brandPrimary,
                    label: fromLabel,
                    textStyle: textStyle,
                    expandLabel: false,
                    onTap: onTapFrom,
                  ),
                  SizedBox(
                    width: arrowWidth,
                    child: Center(
                      child: Icon(
                        Icons.arrow_forward_rounded,
                        size: 13,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  Expanded(
                    child: _RouteSegmentTap(
                      dotColor: AppColors.terracotta,
                      label: toLabel,
                      textStyle: textStyle,
                      expandLabel: true,
                      onTap: onTapTo,
                    ),
                  ),
                ],
              ),
            );
          }

          // When both names together exceed one line, stack cleanly inside
          // the same single box so neither name is clipped or orphaned.
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _RouteSegmentTap(
                dotColor: AppColors.brandPrimary,
                label: fromLabel,
                textStyle: textStyle,
                expandLabel: true,
                verticalPadding: 7,
                onTap: onTapFrom,
              ),
              Divider(height: 1, thickness: 1, color: colors.border),
              _RouteSegmentTap(
                dotColor: AppColors.terracotta,
                label: toLabel,
                textStyle: textStyle,
                expandLabel: true,
                verticalPadding: 7,
                onTap: onTapTo,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _RouteSegmentTap extends StatelessWidget {
  const new({
    required this.dotColor,
    required this.label,
    required this.textStyle,
    required this.expandLabel,
    required this.onTap,
    this.verticalPadding = 0,
  });

  final Color dotColor;
  final String label;
  final TextStyle textStyle;
  final bool expandLabel;
  final double verticalPadding;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final labelWidget = Text(label, style: textStyle);

    return InkWell(
      onTap: onTap,
      borderRadius: AppRadius.roundedSm,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: 8, vertical: verticalPadding),
        child: Row(
          mainAxisSize: expandLabel ? MainAxisSize.max : MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 5),
            if (expandLabel) Expanded(child: labelWidget) else labelWidget,
            const SizedBox(width: 2),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 15,
              color: colors.infoFg,
            ),
          ],
        ),
      ),
    );
  }
}
