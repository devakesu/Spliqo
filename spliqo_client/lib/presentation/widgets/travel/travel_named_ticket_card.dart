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

/// Card for one named passenger ticket row (IRCTC / RedBus / Intercity AC Bus).
///
/// Supports swipe-to-delete (for waitlisted/cancelled passengers), an aesthetic
/// bottom-sheet participant picker, fuzzy auto-match emerald check badge,
/// and per-ticket slot invite link sharing.
class TravelNamedTicketCard extends StatelessWidget {
  const new({
    required this.ticket,
    required this.participants,
    required this.onAssign,
    required this.onDelete,
    required this.onZeroFare,
    required this.onShareSlotInvite,
    this.ticketNumber,
    this.onEdit,
    this.onAddPeople,
    super.key,
  });

  final DraftTravelTicket ticket;
  final int? ticketNumber;
  final List<ParticipantModel> participants;
  final ValueChanged<String?> onAssign;
  final VoidCallback onDelete;
  final VoidCallback onZeroFare;
  final VoidCallback onShareSlotInvite;
  final VoidCallback? onEdit;
  final VoidCallback? onAddPeople;

  ParticipantModel? get _assigned {
    final id = ticket.assignedParticipantId;
    if (id == null) {
      return null;
    }
    return participants.cast<ParticipantModel?>().firstWhere(
      (p) => p?.id == id,
      orElse: () => null,
    );
  }

  Future<void> _showAssignSheet(BuildContext context) async {
    final colors = AppSemanticColors.of(context);
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl)),
      ),
      builder: (ctx) => _AssignTicketSheet(
        ticket: ticket,
        ticketLabel: ticket.displayLabelAt(ticketNumber),
        participants: participants,
        selectedParticipantId: ticket.assignedParticipantId,
        hasAddPeople: onAddPeople != null,
      ),
    );
    if (selected == null) {
      return;
    }
    if (selected == '__add_people__') {
      onAddPeople?.call();
      return;
    }
    if (selected == '__unassign__') {
      onAssign(null);
      return;
    }
    if (selected == '__share_invite__') {
      onShareSlotInvite();
      return;
    }
    onAssign(selected);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final assigned = _assigned;
    final isWlOrCan = ticket.isWaitlistedOrCancelled;

    return Dismissible(
      key: ValueKey('travel_named_${ticket.localId}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => onDelete(),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: AppSpacing.lg),
        decoration: BoxDecoration(
          color: colors.errorSoftBg,
          borderRadius: AppRadius.roundedLg,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.delete_outline_rounded, color: colors.errorFg),
            const SizedBox(width: AppSpacing.xs),
            Text(
              'Remove',
              style: theme.textTheme.labelLarge?.copyWith(
                color: colors.errorFg,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md - 2,
          AppSpacing.sm + 1,
          AppSpacing.xs + 2,
          AppSpacing.sm,
        ),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: AppRadius.roundedLg,
          border: Border.all(
            color: assigned != null ? colors.primaryBorder : colors.border,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Wrap(
                      spacing: AppSpacing.xs + 2,
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          ticket.displayLabelAt(ticketNumber),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: ticket.farePaise == 0
                                ? colors.textMuted
                                : colors.textPrimary,
                            decoration: ticket.farePaise == 0
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        if (ticket.routeLabel != null)
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 1.5),
                                child: Icon(
                                  Icons.route_rounded,
                                  size: 13,
                                  color: colors.infoFg,
                                ),
                              ),
                              const SizedBox(width: 2),
                              Flexible(
                                child: Text(
                                  ticket.routeLabel!,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.infoFg,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        if (isWlOrCan)
                          _StatusChip(
                            label: ticket.bookingStatus == 'cancelled'
                                ? AppStrings.travelCancelledBadge
                                : AppStrings.travelWaitlistedBadge,
                            bg: colors.warningSoftBg,
                            fg: colors.warningFg,
                          ),
                        if (assigned != null && ticket.autoMatched)
                          _StatusChip(
                            label: AppStrings.travelAutoMatchedBadge,
                            icon: Icons.check_circle_rounded,
                            bg: colors.primarySoftBg,
                            fg: colors.primaryFg,
                          ),
                        if (ticket.seatOrClass != null &&
                            ticket.seatOrClass!.trim().isNotEmpty)
                          Text(
                            ticket.seatOrClass!,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    CurrencyFormatter.formatPaise(ticket.farePaise),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: ticket.farePaise == 0
                          ? colors.textMuted
                          : colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _AssigneeTriggerPill(
                      assigned: assigned,
                      onTap: () {
                        unawaited(HapticFeedbackService.selection());
                        unawaited(_showAssignSheet(context));
                      },
                    ),
                  ),
                ),
                if (isWlOrCan && ticket.farePaise > 0)
                  TextButton(
                    onPressed: onZeroFare,
                    style: TextButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      minimumSize: const Size(44, 34),
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      foregroundColor: colors.warningFg,
                    ),
                    child: const Text('Mark ₹0'),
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
                IconButton(
                  tooltip: 'Remove ticket',
                  onPressed: () {
                    unawaited(HapticFeedbackService.lightImpact());
                    onDelete();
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
          ],
        ),
      ),
    );
  }
}

class _AssigneeTriggerPill extends StatelessWidget {
  const new({required this.assigned, required this.onTap});

  final ParticipantModel? assigned;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isAssigned = assigned != null;

    return Semantics(
      button: true,
      label: isAssigned
          ? 'Assigned to ${assigned!.displayName}. Tap to change.'
          : AppStrings.travelAssignToPrompt,
      child: Material(
        color: isAssigned ? colors.primarySoftBg : colors.infoSoftBg,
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
              border: Border.all(
                color: isAssigned ? colors.primaryBorder : colors.infoBorder,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (isAssigned)
                  ParticipantAvatar(
                    seed: assigned!.avatarSeed,
                    displayName: assigned!.displayName,
                    isHost: assigned!.role == ParticipantRole.host,
                    radius: 10,
                  )
                else
                  Icon(
                    Icons.person_add_alt_1_rounded,
                    size: 15,
                    color: colors.infoFg,
                  ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    isAssigned
                        ? assigned!.displayName
                        : AppStrings.travelAssignToPrompt,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: isAssigned ? colors.primaryFg : colors.infoFg,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: isAssigned ? colors.primaryFg : colors.infoFg,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AssignTicketSheet extends StatelessWidget {
  const new({
    required this.ticket,
    required this.ticketLabel,
    required this.participants,
    required this.selectedParticipantId,
    required this.hasAddPeople,
  });

  final DraftTravelTicket ticket;
  final String ticketLabel;
  final List<ParticipantModel> participants;
  final String? selectedParticipantId;
  final bool hasAddPeople;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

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
                      Icons.assignment_ind_rounded,
                      color: colors.infoFg,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Text(
                      'Assign Ticket',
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
            // Flat summary strip (no outer box border for clear hierarchy)
            Container(
              color: colors.surfaceVariant.withAlpha(110),
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.confirmation_number_rounded,
                    color: colors.infoFg,
                    size: 20,
                  ),
                  const SizedBox(width: AppSpacing.sm + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ticketLabel,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        if (ticket.routeLabel != null)
                          Text(
                            ticket.routeLabel!,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colors.infoFg,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text(
                    CurrencyFormatter.formatPaise(ticket.farePaise),
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: colors.border),
            // Borderless selectable people list
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                children: [
                  for (final p in participants)
                    _AssignParticipantRow(
                      participant: p,
                      isSelected: p.id == selectedParticipantId,
                      onTap: () {
                        unawaited(HapticFeedbackService.selection());
                        Navigator.of(context).pop(p.id);
                      },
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Hide Share Invite & Add Contacts once assigned == qty (1/1).
                  if (selectedParticipantId == null) ...[
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () =>
                                Navigator.of(context).pop('__share_invite__'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 48),
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm,
                                vertical: AppSpacing.xs,
                              ),
                              backgroundColor: colors.actionPrimaryBg,
                              foregroundColor: AppColors.white,
                              shape: const RoundedRectangleBorder(
                                borderRadius: AppRadius.roundedMd,
                              ),
                            ),
                            icon: const Icon(Icons.link_rounded, size: 18),
                            label: const FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'Share Invite',
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (hasAddPeople) ...[
                          const SizedBox(width: AppSpacing.sm),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  Navigator.of(context).pop('__add_people__'),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 48),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.sm,
                                  vertical: AppSpacing.xs,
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
                              label: const FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  'Add Contacts',
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      'Send a unique link to claim this ticket',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.textMuted,
                      ),
                    ),
                  ] else
                    TextButton.icon(
                      onPressed: () =>
                          Navigator.of(context).pop('__unassign__'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size.fromHeight(44),
                        foregroundColor: colors.errorFg,
                      ),
                      icon: const Icon(Icons.person_remove_outlined, size: 18),
                      label: const Text(
                        'Unassign ticket',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AssignParticipantRow extends StatelessWidget {
  const new({
    required this.participant,
    required this.isSelected,
    required this.onTap,
  });

  final ParticipantModel participant;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isHost = participant.role == ParticipantRole.host;

    return Material(
      color: isSelected ? colors.primarySoftBg : colors.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.sm + 4,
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
                    if (isHost)
                      _StatusChip(
                        label: 'Host · You',
                        bg: colors.warningBadgeBg,
                        fg: colors.warningFg,
                      )
                    else if (participant.isPlaceholder)
                      _StatusChip(
                        label: 'Invite to Spliqo',
                        bg: colors.warningSoftBg,
                        fg: colors.warningFg,
                      ),
                  ],
                ),
              ),
              if (isSelected)
                Icon(Icons.check_circle_rounded, color: colors.primaryFg),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const new({
    required this.label,
    required this.bg,
    required this.fg,
    this.icon,
  });

  final String label;
  final Color bg;
  final Color fg;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(color: bg, borderRadius: AppRadius.roundedFull),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: fg),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
