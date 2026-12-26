import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';

/// Row rendering an individual participant with badges for the 3 independent states:
/// 1. Item Selection (Not started / Selecting / Completed)
/// 2. Payment Preference (Undecided / Self-pay / Host-pays)
/// 3. Payment Status (Unpaid / Pending / Paid / Waived)
class ParticipantStatusRow extends StatelessWidget {
  const new({
    required this.participant,
    this.settlement,
    this.hasClaims = false,
    this.isCurrentUser = false,
    this.category = SessionCategory.food,
    this.onRemove,
    super.key,
  });

  final ParticipantModel participant;
  final SettlementModel? settlement;
  final bool hasClaims;
  final bool isCurrentUser;
  final SessionCategory category;
  final VoidCallback? onRemove;

  Widget _buildSelectionBadge(AppSemanticColors colors) {
    if (participant.isSelectionCompleted) {
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 3,
        ),
        decoration: BoxDecoration(
          color: colors.successSoftBg,
          borderRadius: AppRadius.roundedSm,
          border: Border.all(color: colors.successBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 12, color: colors.successFg),
            const SizedBox(width: 4),
            Text(
              'Completed',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: colors.successFg,
              ),
            ),
          ],
        ),
      );
    }

    if (hasClaims) {
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.sm,
          vertical: 3,
        ),
        decoration: BoxDecoration(
          color: colors.infoSoftBg,
          borderRadius: AppRadius.roundedSm,
          border: Border.all(color: colors.infoBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit_rounded, size: 12, color: colors.infoFg),
            const SizedBox(width: 4),
            Text(
              'Selecting',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: colors.infoFg,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: colors.neutralBadgeBg,
        borderRadius: AppRadius.roundedSm,
      ),
      child: Text(
        'Not started',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: colors.neutralBadgeFg,
        ),
      ),
    );
  }

  Widget? _buildPaymentBadge(AppSemanticColors colors) {
    if (settlement == null) {
      return null;
    }

    final payStatus = settlement!.payStatus;
    final Color fgColor;
    final Color bgColor;
    final IconData icon;
    final String text;

    switch (payStatus) {
      case PayStatus.paid:
        fgColor = colors.successFg;
        bgColor = colors.successSoftBg;
        icon = Icons.check_circle_rounded;
        text = 'Paid';
      case PayStatus.pending:
        fgColor = colors.warningFg;
        bgColor = colors.warningSoftBg;
        icon = Icons.hourglass_top_rounded;
        text = 'Pending Confirmation';
      case PayStatus.unpaid:
        fgColor = colors.errorFg;
        bgColor = colors.errorSoftBg;
        icon = Icons.pending_rounded;
        text = settlement!.payPreference == PayPreference.payLater
            ? 'Pay later'
            : 'Unpaid';
    }

    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm,
        vertical: 3,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: AppRadius.roundedSm,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fgColor),
          const SizedBox(width: 4),
          Text(
            text,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: fgColor,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final isHost = participant.role == ParticipantRole.host;
    final paymentBadge = _buildPaymentBadge(colors);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.sm,
      ),
      child: Row(
        children: [
          ParticipantAvatar(
            seed: participant.avatarSeed,
            displayName: participant.displayName,
            isHost: isHost,
            radius: 18,
          ),
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: AppSpacing.xs + 2,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      isCurrentUser
                          ? '${participant.displayName} (You)'
                          : participant.displayName,
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: colors.textPrimary,
                      ),
                    ),
                    if (isHost)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: colors.warningBadgeBg,
                          borderRadius: AppRadius.roundedSm,
                        ),
                        child: Text(
                          AppStrings.activeSplitHostBadge,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: colors.warningFg,
                          ),
                        ),
                      ),
                    if (participant.isPlaceholder)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: colors.infoSoftBg,
                          borderRadius: AppRadius.roundedSm,
                          border: Border.all(color: colors.infoBorder),
                        ),
                        child: Text(
                          AppStrings.travelContactBadge,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: colors.infoFg,
                          ),
                        ),
                      ),
                  ],
                ),
                if (settlement != null &&
                    settlement!.payPreference != PayPreference.undecided)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(switch (settlement!.payPreference) {
                      PayPreference.payToHost => 'Preference: Pay to Host',
                      PayPreference.payRestaurant =>
                        'Preference: ${SessionTerminology(category).paidDirectBadge}',
                      PayPreference.payLater => 'Preference: Pay Later',
                      PayPreference.undecided => '',
                    }, style: TextStyle(fontSize: 11, color: colors.textMuted)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _buildSelectionBadge(colors),
              if (paymentBadge != null) ...[
                const SizedBox(height: 4),
                paymentBadge,
              ],
            ],
          ),
          if (onRemove != null && !isHost) ...[
            const SizedBox(width: AppSpacing.xs),
            IconButton(
              onPressed: onRemove,
              tooltip: AppStrings.removeParticipantTooltip,
              style: IconButton.styleFrom(
                foregroundColor: colors.errorFg,
                minimumSize: const Size(48, 48),
              ),
              icon: const Icon(Icons.person_remove_outlined, size: 20),
            ),
          ],
        ],
      ),
    );
  }
}
