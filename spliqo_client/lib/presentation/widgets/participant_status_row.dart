import 'package:flutter/material.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/domain/models/session.dart';

/// Row rendering an individual participant with badges for the 3 independent states:
/// 1. Item Selection (Pending / Selecting / Completed)
/// 2. Payment Preference (Undecided / Self-pay / Host-pays)
/// 3. Payment Status (Unpaid / Pending / Paid / Waived)
class ParticipantStatusRow extends StatelessWidget {
  const new({
    required this.participant,
    this.settlement,
    this.hasClaims = false,
    this.isCurrentUser = false,
    super.key,
  });

  final ParticipantModel participant;
  final SettlementModel? settlement;
  final bool hasClaims;
  final bool isCurrentUser;

  Widget _buildSelectionBadge(AppSemanticColors colors) {
    if (participant.isSelectionCompleted) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: colors.successSoftBg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check, size: 12, color: colors.successFg),
            const SizedBox(width: 4),
            Text(
              'Completed',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: colors.successFg,
              ),
            ),
          ],
        ),
      );
    }

    if (hasClaims) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: colors.infoSoftBg,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.edit, size: 12, color: colors.infoFg),
            const SizedBox(width: 4),
            Text(
              'Selecting',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: colors.infoFg,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: colors.neutralBadgeBg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        'Not started',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w500,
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
        icon = Icons.check_circle;
        text = 'Paid';
      case PayStatus.waived:
        fgColor = colors.tealFg;
        bgColor = colors.tealSoftBg;
        icon = Icons.handshake;
        text = 'Waived';
      case PayStatus.pending:
        fgColor = colors.warningFg;
        bgColor = colors.warningSoftBg;
        icon = Icons.hourglass_top;
        text = 'Pending Confirmation';
      case PayStatus.unpaid:
        fgColor = colors.errorFg;
        bgColor = colors.errorSoftBg;
        icon = Icons.pending;
        text = settlement!.payPreference == PayPreference.hostPays
            ? 'Host requested'
            : 'Unpaid';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(6),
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
              fontWeight: FontWeight.w600,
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          CircleAvatar(
            radius: 18,
            backgroundColor: isHost
                ? colors.hostAvatarBg
                : colors.guestAvatarBg,
            child: Text(
              participant.displayName.isNotEmpty
                  ? participant.displayName[0].toUpperCase()
                  : '?',
              style: TextStyle(
                color: colors.avatarText,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      participant.displayName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                    if (isCurrentUser)
                      const Text(
                        ' (You)',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    if (isHost)
                      Container(
                        margin: const EdgeInsets.only(left: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1,
                        ),
                        decoration: BoxDecoration(
                          color: colors.warningSoftBg,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          'Host',
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: colors.warningFg,
                          ),
                        ),
                      ),
                  ],
                ),
                if (settlement != null &&
                    settlement!.payPreference != PayPreference.undecided)
                  Text(
                    settlement!.payPreference == PayPreference.selfPay
                        ? 'Preference: Self-pay'
                        : 'Preference: Host pays',
                    style: TextStyle(fontSize: 11, color: colors.textMuted),
                  ),
              ],
            ),
          ),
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
        ],
      ),
    );
  }
}
