import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';

/// Card for one named passenger ticket row (IRCTC / RedBus / Intercity AC Bus).
///
/// Supports swipe-to-delete (for waitlisted/cancelled passengers), inline
/// participant assignment dropdown chip, fuzzy auto-match emerald check badge,
/// and per-ticket slot invite link sharing.
class TravelNamedTicketCard extends StatelessWidget {
  const new({
    required this.ticket,
    required this.participants,
    required this.onAssign,
    required this.onDelete,
    required this.onZeroFare,
    required this.onShareSlotInvite,
    super.key,
  });

  final DraftTravelTicket ticket;
  final List<ParticipantModel> participants;
  final ValueChanged<String?> onAssign;
  final VoidCallback onDelete;
  final VoidCallback onZeroFare;
  final VoidCallback onShareSlotInvite;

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
        padding: const EdgeInsets.all(AppSpacing.md),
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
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
                            ticket.displayLabel,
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
                        ],
                      ),
                      if (ticket.seatOrClass != null &&
                          ticket.seatOrClass!.trim().isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          ticket.seatOrClass!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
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
            const SizedBox(height: AppSpacing.sm + 2),
            Wrap(
              spacing: AppSpacing.sm,
              runSpacing: AppSpacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _AssigneeMenuChip(
                  assigned: assigned,
                  participants: participants,
                  onAssign: onAssign,
                ),
                IconButton(
                  tooltip: AppStrings.travelSlotInviteTooltip,
                  onPressed: onShareSlotInvite,
                  style: IconButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: colors.infoFg,
                  ),
                  icon: const Icon(Icons.link_rounded, size: 20),
                ),
                if (isWlOrCan && ticket.farePaise > 0)
                  TextButton(
                    onPressed: onZeroFare,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 48),
                      foregroundColor: colors.warningFg,
                    ),
                    child: const Text('Mark ₹0'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AssigneeMenuChip extends StatelessWidget {
  const new({
    required this.assigned,
    required this.participants,
    required this.onAssign,
  });

  final ParticipantModel? assigned;
  final List<ParticipantModel> participants;
  final ValueChanged<String?> onAssign;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isAssigned = assigned != null;

    return PopupMenuButton<String>(
      tooltip: AppStrings.travelAssignToPrompt,
      onSelected: (value) => onAssign(value == '__unassign__' ? null : value),
      itemBuilder: (context) => [
        for (final p in participants)
          PopupMenuItem<String>(
            value: p.id,
            child: Row(
              children: [
                ParticipantAvatar(
                  seed: p.avatarSeed,
                  displayName: p.displayName,
                  isHost: p.role == ParticipantRole.host,
                  radius: 12,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(child: Text(p.displayName)),
                if (p.id == assigned?.id)
                  Icon(Icons.check_rounded, color: colors.primaryFg, size: 18),
              ],
            ),
          ),
        if (isAssigned) ...[
          const PopupMenuDivider(),
          PopupMenuItem<String>(
            value: '__unassign__',
            child: Text('Unassign', style: TextStyle(color: colors.errorFg)),
          ),
        ],
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm + 4,
          vertical: AppSpacing.xs + 2,
        ),
        decoration: BoxDecoration(
          color: isAssigned ? colors.primarySoftBg : colors.infoSoftBg,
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
                radius: 11,
              )
            else
              Icon(
                Icons.person_add_alt_1_rounded,
                size: 16,
                color: colors.infoFg,
              ),
            const SizedBox(width: AppSpacing.xs + 2),
            Text(
              isAssigned
                  ? assigned!.displayName
                  : AppStrings.travelAssignToPrompt,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: isAssigned ? colors.primaryFg : colors.infoFg,
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.arrow_drop_down_rounded,
              size: 18,
              color: isAssigned ? colors.primaryFg : colors.infoFg,
            ),
          ],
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
