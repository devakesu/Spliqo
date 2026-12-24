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

/// Compact unnamed ticket card titled by route icon + route (or fare if no route).
///
/// Tapping the assignee pill opens a clean bottom sheet ([_AssignBucketSheet])
/// where hosts can assign/unassign participants with live `− count +` steppers,
/// share a slot invite link, or add contacts — keeping the main screen tidy even
/// with large groups.
class TravelFareBucketCard extends StatelessWidget {
  const new({
    required this.bucket,
    required this.participants,
    required this.assignedInOtherBuckets,
    required this.allowMultiPerPerson,
    required this.onUpdateParticipantCount,
    required this.onAddCount,
    required this.onRemoveCount,
    required this.onShareOpenSlot,
    this.hasMultipleBuckets = false,
    this.onAllowMultiChanged,
    this.onEdit,
    this.onDelete,
    this.onAddPeople,
    super.key,
  });

  final FareBucketGroup bucket;
  final List<ParticipantModel> participants;
  final Set<String> assignedInOtherBuckets;
  final bool allowMultiPerPerson;
  final bool hasMultipleBuckets;
  final ValueChanged<bool>? onAllowMultiChanged;
  final void Function(String participantId, int delta) onUpdateParticipantCount;
  final VoidCallback onAddCount;
  final VoidCallback onRemoveCount;
  final VoidCallback onShareOpenSlot;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;
  final VoidCallback? onAddPeople;

  String get _titleText =>
      bucket.routeLabel ??
      '${CurrencyFormatter.formatPaise(bucket.farePaise)} Fare';

  IconData get _titleIcon => bucket.routeLabel != null
      ? Icons.route_rounded
      : Icons.confirmation_number_outlined;

  Future<void> _openAssignSheet(BuildContext context) async {
    final colors = AppSemanticColors.of(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (_) => _AssignBucketSheet(
        titleText: _titleText,
        titleIcon: _titleIcon,
        farePaise: bucket.farePaise,
        totalCount: bucket.totalCount,
        initialCounts: bucket.countsByParticipant,
        participants: participants,
        assignedInOtherBuckets: assignedInOtherBuckets,
        initialAllowMulti: allowMultiPerPerson,
        hasMultipleBuckets: hasMultipleBuckets,
        hasAddPeople: onAddPeople != null,
        onUpdateParticipantCount: onUpdateParticipantCount,
        onAllowMultiChanged: onAllowMultiChanged,
      ),
    );
    if (action == '__share_invite__') {
      onShareOpenSlot();
    } else if (action == '__add_people__') {
      onAddPeople?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final counts = bucket.countsByParticipant;
    final isComplete = bucket.isComplete;

    final assignedSummary = _buildAssignedSummary(counts);

    return Container(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md - 2,
        AppSpacing.sm + 1,
        AppSpacing.xs + 2,
        AppSpacing.sm + 2,
      ),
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
          // Row 1: Route icon + route title (no "Ticket 1/2"), status badge, edit/remove.
          Row(
            children: [
              Icon(_titleIcon, size: 17, color: colors.infoFg),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _titleText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: colors.textPrimary,
                  ),
                ),
              ),
              if (onEdit != null)
                IconButton(
                  tooltip: 'Edit ticket',
                  onPressed: () {
                    unawaited(HapticFeedbackService.selection());
                    onEdit!();
                  },
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(38, 36),
                    foregroundColor: colors.infoFg,
                  ),
                  icon: const Icon(Icons.edit_outlined, size: 18),
                ),
              if (onDelete != null)
                IconButton(
                  tooltip: 'Remove ticket',
                  onPressed: () {
                    unawaited(HapticFeedbackService.lightImpact());
                    onDelete!();
                  },
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(38, 36),
                    foregroundColor: colors.errorFg,
                  ),
                  icon: const Icon(Icons.delete_outline_rounded, size: 18),
                ),
            ],
          ),
          const SizedBox(height: 2),
          // Row 2: Fare/subtotal + compact Qty stepper.
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    bucket.totalCount > 1
                        ? '${CurrencyFormatter.formatPaise(bucket.farePaise)} each · ${CurrencyFormatter.formatPaise(bucket.farePaise * bucket.totalCount)}'
                        : CurrencyFormatter.formatPaise(bucket.farePaise),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colors.textSecondary,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Text(
                  'Qty',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.textMuted,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                IconButton(
                  tooltip: 'Remove one ticket from bucket',
                  onPressed: onRemoveCount,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(36, 34),
                    foregroundColor: colors.textSecondary,
                  ),
                  icon: const Icon(
                    Icons.remove_circle_outline_rounded,
                    size: 20,
                  ),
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
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(36, 34),
                    foregroundColor: colors.infoFg,
                  ),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          // Row 3: Clean trigger pill opening the assignment bottom sheet.
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _BucketAssignTriggerPill(
                label: assignedSummary.label,
                assignedCount: bucket.assignedCount,
                totalCount: bucket.totalCount,
                avatars: assignedSummary.avatars,
                isComplete: isComplete,
                onTap: () {
                  unawaited(HapticFeedbackService.selection());
                  unawaited(_openAssignSheet(context));
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  ({String label, List<ParticipantModel> avatars}) _buildAssignedSummary(
    Map<String, int> counts,
  ) {
    final assignedPeople = <ParticipantModel>[];
    for (final p in participants) {
      if ((counts[p.id] ?? 0) > 0) {
        assignedPeople.add(p);
      }
    }
    final assigned = bucket.assignedCount;
    final total = bucket.totalCount;
    if (assigned == 0) {
      return (label: 'Assign ($assigned / $total)', avatars: const []);
    }
    if (assigned == total) {
      if (assignedPeople.length == 1) {
        final p = assignedPeople.first;
        final cnt = counts[p.id] ?? 1;
        return (
          label: cnt > 1 ? '${p.displayName} ×$cnt' : p.displayName,
          avatars: assignedPeople,
        );
      }
      if (assignedPeople.length == 2) {
        final names = assignedPeople
            .map((p) {
              final cnt = counts[p.id] ?? 1;
              return cnt > 1 ? '${p.displayName} ×$cnt' : p.displayName;
            })
            .join(', ');
        return (label: '$names ($assigned / $total)', avatars: assignedPeople);
      }
      return (
        label: '${assignedPeople.length} people ($assigned / $total)',
        avatars: assignedPeople.take(3).toList(),
      );
    }
    return (
      label: 'Assigned $assigned / $total',
      avatars: assignedPeople.take(3).toList(),
    );
  }
}

class _BucketAssignTriggerPill extends StatelessWidget {
  const new({
    required this.label,
    required this.assignedCount,
    required this.totalCount,
    required this.avatars,
    required this.isComplete,
    required this.onTap,
  });

  final String label;
  final int assignedCount;
  final int totalCount;
  final List<ParticipantModel> avatars;
  final bool isComplete;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isPartial = assignedCount > 0 && !isComplete;

    final bgColor = isComplete
        ? colors.primarySoftBg
        : (isPartial ? colors.warningSoftBg : colors.infoSoftBg);
    final borderColor = isComplete
        ? colors.primaryBorder
        : (isPartial ? colors.warningBorder : colors.infoBorder);
    final fgColor = isComplete
        ? colors.primaryFg
        : (isPartial ? colors.warningFg : colors.infoFg);

    return Semantics(
      button: true,
      label: '$label. Tap to assign travellers.',
      child: Material(
        color: bgColor,
        borderRadius: AppRadius.roundedFull,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedFull,
          child: Container(
            constraints: const BoxConstraints(minHeight: 34),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 2,
              vertical: 4,
            ),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedFull,
              border: Border.all(color: borderColor),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (avatars.isNotEmpty)
                  for (var i = 0; i < avatars.length; i++) ...[
                    if (i > 0) const SizedBox(width: 2),
                    ParticipantAvatar(
                      seed: avatars[i].avatarSeed,
                      displayName: avatars[i].displayName,
                      isHost: avatars[i].role == ParticipantRole.host,
                      radius: 10,
                    ),
                  ]
                else
                  Icon(
                    Icons.person_add_alt_1_rounded,
                    size: 15,
                    color: fgColor,
                  ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: fgColor,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                if (isComplete) ...[
                  const SizedBox(width: 4),
                  Icon(Icons.check_circle_rounded, size: 14, color: fgColor),
                ],
                const SizedBox(width: 2),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: fgColor,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AssignBucketSheet extends StatefulWidget {
  const new({
    required this.titleText,
    required this.titleIcon,
    required this.farePaise,
    required this.totalCount,
    required this.initialCounts,
    required this.participants,
    required this.assignedInOtherBuckets,
    required this.initialAllowMulti,
    required this.hasMultipleBuckets,
    required this.hasAddPeople,
    required this.onUpdateParticipantCount,
    this.onAllowMultiChanged,
  });

  final String titleText;
  final IconData titleIcon;
  final int farePaise;
  final int totalCount;
  final Map<String, int> initialCounts;
  final List<ParticipantModel> participants;
  final Set<String> assignedInOtherBuckets;
  final bool initialAllowMulti;
  final bool hasMultipleBuckets;
  final bool hasAddPeople;
  final void Function(String participantId, int delta) onUpdateParticipantCount;
  final ValueChanged<bool>? onAllowMultiChanged;

  @override
  State<_AssignBucketSheet> createState() => _AssignBucketSheetState();
}

class _AssignBucketSheetState extends State<_AssignBucketSheet> {
  late final Map<String, int> _counts;
  late bool _allowMulti;

  @override
  void initState() {
    super.initState();
    _counts = Map<String, int>.of(widget.initialCounts);
    _allowMulti = widget.initialAllowMulti;
  }

  int get _assignedTotal => _counts.values.fold<int>(0, (sum, c) => sum + c);
  bool get _isComplete => _assignedTotal >= widget.totalCount;

  void _changeCount(String participantId, int delta) {
    final current = _counts[participantId] ?? 0;
    if (delta > 0 && _isComplete) {
      return;
    }
    if (delta < 0 && current <= 0) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    setState(() {
      final next = current + delta;
      if (next <= 0) {
        _counts.remove(participantId);
      } else {
        _counts[participantId] = next;
      }
    });
    widget.onUpdateParticipantCount(participantId, delta);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
    final assigned = _assignedTotal;
    final total = widget.totalCount;
    final isComplete = _isComplete;

    final visibleParticipants = [
      for (final p in widget.participants)
        if (_allowMulti ||
            !widget.assignedInOtherBuckets.contains(p.id) ||
            (_counts[p.id] ?? 0) > 0)
          p,
    ];

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: AppSpacing.sm + 2),
                decoration: BoxDecoration(
                  color: colors.borderStrong,
                  borderRadius: AppRadius.roundedFull,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.xs,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.infoSoftBg,
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(color: colors.infoBorder),
                    ),
                    child: Icon(
                      Icons.group_add_rounded,
                      color: colors.infoFg,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Text(
                      'Assign Tickets',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: colors.textMuted,
                    ),
                    icon: const Icon(Icons.close_rounded, size: 22),
                  ),
                ],
              ),
            ),
            // Flat tinted summary strip with live assigned / qty counter.
            Container(
              color: colors.surfaceVariant.withAlpha(110),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Icon(widget.titleIcon, color: colors.infoFg, size: 20),
                  const SizedBox(width: AppSpacing.sm + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.titleText,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          total > 1
                              ? '${CurrencyFormatter.formatPaise(widget.farePaise)} each · ${CurrencyFormatter.formatPaise(widget.farePaise * total)}'
                              : CurrencyFormatter.formatPaise(widget.farePaise),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm + 2,
                      vertical: 4,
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
                          '$assigned / $total assigned',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: isComplete
                                ? colors.primaryFg
                                : colors.warningFg,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (widget.hasMultipleBuckets)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.xs,
                  AppSpacing.md,
                  0,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        AppStrings.travelMultiTicketToggle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                    Switch.adaptive(
                      value: _allowMulti,
                      activeTrackColor: colors.infoFg,
                      onChanged: (v) {
                        setState(() => _allowMulti = v);
                        widget.onAllowMultiChanged?.call(v);
                      },
                    ),
                  ],
                ),
              ),
            Divider(height: 1, color: colors.border),
            Flexible(
              child: visibleParticipants.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      child: Text(
                        'Everyone is already assigned to another ticket. Enable "Multiple tickets per person" or add contacts.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    )
                  : ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(
                        vertical: AppSpacing.xs,
                      ),
                      children: [
                        for (final p in visibleParticipants)
                          _BucketParticipantRow(
                            participant: p,
                            assignedCount: _counts[p.id] ?? 0,
                            canIncrement: !isComplete,
                            onIncrement: () => _changeCount(p.id, 1),
                            onDecrement: () => _changeCount(p.id, -1),
                          ),
                      ],
                    ),
            ),
            Divider(height: 1, color: colors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.md,
              ),
              child: !isComplete
                  ? Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () =>
                                Navigator.of(context).pop('__share_invite__'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                              ),
                              backgroundColor: colors.primaryFg,
                              foregroundColor: AppColors.white,
                              shape: const RoundedRectangleBorder(
                                borderRadius: AppRadius.roundedMd,
                              ),
                            ),
                            icon: const Icon(Icons.link_rounded, size: 18),
                            label: const Text(
                              'Share Invite',
                              maxLines: 1,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        if (widget.hasAddPeople) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  Navigator.of(context).pop('__add_people__'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                ),
                                foregroundColor: colors.infoFg,
                                side: BorderSide(color: colors.infoBorder),
                                shape: const RoundedRectangleBorder(
                                  borderRadius: AppRadius.roundedMd,
                                ),
                              ),
                              icon: const Icon(
                                Icons.person_add_alt_1_rounded,
                                size: 18,
                              ),
                              label: const Text(
                                'Add Contacts',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    )
                  : FilledButton.icon(
                      onPressed: () => Navigator.of(context).pop(),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(48),
                        backgroundColor: colors.primaryFg,
                        foregroundColor: AppColors.white,
                        shape: const RoundedRectangleBorder(
                          borderRadius: AppRadius.roundedMd,
                        ),
                      ),
                      icon: const Icon(Icons.check_rounded, size: 19),
                      label: const Text(
                        'Done',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BucketParticipantRow extends StatelessWidget {
  const new({
    required this.participant,
    required this.assignedCount,
    required this.canIncrement,
    required this.onIncrement,
    required this.onDecrement,
  });

  final ParticipantModel participant;
  final int assignedCount;
  final bool canIncrement;
  final VoidCallback onIncrement;
  final VoidCallback onDecrement;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isHost = participant.role == ParticipantRole.host;
    final isAssigned = assignedCount > 0;

    return Material(
      color: isAssigned ? colors.primarySoftBg : colors.surface,
      child: InkWell(
        onTap: canIncrement ? onIncrement : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm + 2,
          ),
          child: Row(
            children: [
              ParticipantAvatar(
                seed: participant.avatarSeed,
                displayName: participant.displayName,
                isHost: isHost,
                radius: 19,
              ),
              const SizedBox(width: AppSpacing.sm + 4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      participant.displayName,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isHost
                          ? 'Host · You'
                          : (participant.isPlaceholder
                                ? 'Invite to Spliqo'
                                : 'On Spliqo'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: isHost
                            ? colors.warningFg
                            : (participant.isPlaceholder
                                  ? colors.textMuted
                                  : colors.primaryFg),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              if (isAssigned)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip:
                          'Remove one ticket from ${participant.displayName}',
                      onPressed: onDecrement,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(40, 40),
                        foregroundColor: colors.textPrimary,
                      ),
                      icon: const Icon(
                        Icons.remove_circle_outline_rounded,
                        size: 22,
                      ),
                    ),
                    SizedBox(
                      width: 22,
                      child: Text(
                        '$assignedCount',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w900,
                          color: colors.primaryFg,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip:
                          'Assign another ticket to ${participant.displayName}',
                      onPressed: canIncrement ? onIncrement : null,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(40, 40),
                        foregroundColor: colors.primaryFg,
                      ),
                      icon: const Icon(
                        Icons.add_circle_outline_rounded,
                        size: 22,
                      ),
                    ),
                  ],
                )
              else
                IconButton(
                  tooltip: 'Assign ticket to ${participant.displayName}',
                  onPressed: canIncrement ? onIncrement : null,
                  style: IconButton.styleFrom(
                    minimumSize: const Size(40, 40),
                    foregroundColor: canIncrement
                        ? colors.infoFg
                        : colors.textMuted,
                  ),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 22),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
