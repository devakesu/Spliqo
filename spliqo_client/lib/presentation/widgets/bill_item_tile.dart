import 'dart:async';

import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Sleek, tap-to-claim bill item card for the live claiming room.
///
/// Replaces the bulky square checkbox with a compact circular claim indicator,
/// clear price-first typography, exact integer-paise shared math (`splitExact`),
/// food-icon participant pills, and non-color-only unclaimed/locked states.
class BillItemTile extends StatelessWidget {
  const new({
    required this.item,
    required this.isClaimedByMe,
    required this.claimants,
    required this.onToggleClaim,
    this.mySharePaise,
    this.currentParticipantId,
    this.isPending = false,
    this.isFrozen = false,
    super.key,
  });

  final BillItemModel item;
  final bool isClaimedByMe;
  final List<ParticipantModel> claimants;
  final VoidCallback onToggleClaim;
  final int? mySharePaise;
  final String? currentParticipantId;
  final bool isPending;
  final bool isFrozen;

  void _handleTap() {
    if (isFrozen || isPending) {
      return;
    }
    unawaited(HapticFeedbackService.selection());
    onToggleClaim();
  }

  int? _resolveDisplaySharePaise() {
    if (mySharePaise != null) {
      return mySharePaise;
    }
    if (claimants.length <= 1) {
      return null;
    }
    final weights = <String, int>{for (final p in claimants) p.id: 1};
    final shares = splitExact(item.pricePaise, weights);
    if (currentParticipantId != null &&
        shares.containsKey(currentParticipantId)) {
      return shares[currentParticipantId];
    }
    return shares.values.first;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isShared = claimants.length > 1;
    final isUnclaimed = claimants.isEmpty;
    final sharedEachPaise = _resolveDisplaySharePaise();

    final borderColor = isClaimedByMe
        ? colors.primaryBorder
        : isUnclaimed
        ? colors.border
        : colors.borderStrong.withValues(alpha: 0.7);
    final bgColor = isClaimedByMe ? colors.primarySoftBg : colors.surface;

    return Semantics(
      checked: isClaimedByMe,
      enabled: !isFrozen && !isPending,
      label:
          '${item.name}, ${CurrencyFormatter.formatPaise(item.pricePaise)}, '
          '${isUnclaimed ? "unclaimed" : "${claimants.length} claiming"}',
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.xs,
        ),
        child: Material(
          color: bgColor,
          shape: RoundedRectangleBorder(
            borderRadius: AppRadius.roundedLg,
            side: BorderSide(
              color: borderColor,
              width: isClaimedByMe ? 1.4 : 1,
            ),
          ),
          child: InkWell(
            onTap: isFrozen || isPending ? null : _handleTap,
            borderRadius: AppRadius.roundedLg,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 62),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.md - 2,
                  vertical: AppSpacing.sm + 4,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _DishStatusBadge(
                          isClaimed: isClaimedByMe,
                          isUnclaimed: isUnclaimed,
                          isPending: isPending,
                          isFrozen: isFrozen,
                          colors: colors,
                          disableAnimations: disableAnimations,
                        ),
                        const SizedBox(width: AppSpacing.sm + 4),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.name,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colors.textPrimary,
                                  letterSpacing: -0.1,
                                ),
                              ),
                              const SizedBox(height: 2),
                              if (isShared && sharedEachPaise != null)
                                Text(
                                  isClaimedByMe
                                      ? 'Shared by ${claimants.length} · your share ${CurrencyFormatter.formatPaise(sharedEachPaise)}'
                                      : 'Shared by ${claimants.length} · ~${CurrencyFormatter.formatPaise(sharedEachPaise)} each',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: isClaimedByMe
                                        ? colors.primaryFg
                                        : colors.infoFg,
                                    fontWeight: FontWeight.w600,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                )
                              else if (isUnclaimed)
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.schedule_rounded,
                                      size: 12,
                                      color: colors.warningFg,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      AppStrings.unclaimedTag,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.warningFg,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              CurrencyFormatter.formatPaise(item.pricePaise),
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            if (isFrozen)
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.lock_rounded,
                                    size: 11,
                                    color: colors.textMuted,
                                  ),
                                  const SizedBox(width: 3),
                                  Text(
                                    'Locked',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 10,
                                      color: colors.textMuted,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              )
                            else if (isClaimedByMe)
                              Text(
                                'Claimed',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  color: colors.primaryFg,
                                  fontWeight: FontWeight.w700,
                                ),
                              )
                            else
                              Text(
                                'Tap to claim',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  fontSize: 10,
                                  color: colors.textMuted,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                    if (claimants.isNotEmpty) ...[
                      const SizedBox(height: AppSpacing.sm),
                      Padding(
                        padding: const EdgeInsets.only(left: 44),
                        child: Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: AppSpacing.xs,
                          children: claimants.map((p) {
                            final isMe = p.id == currentParticipantId;
                            return Container(
                              padding: const EdgeInsets.fromLTRB(3, 2, 8, 2),
                              decoration: BoxDecoration(
                                color: isMe
                                    ? colors.surface
                                    : colors.surfaceVariant,
                                borderRadius: AppRadius.roundedFull,
                                border: Border.all(
                                  color: isMe
                                      ? colors.primaryBorder
                                      : colors.border,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  ParticipantAvatar(
                                    seed: p.userId.isNotEmpty ? p.userId : p.id,
                                    displayName: p.displayName,
                                    isHost: p.role == ParticipantRole.host,
                                    radius: 9,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    isMe ? 'You' : p.displayName,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      fontSize: 11,
                                      fontWeight: isMe
                                          ? FontWeight.w800
                                          : FontWeight.w600,
                                      color: colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DishStatusBadge extends StatelessWidget {
  const new({
    required this.isClaimed,
    required this.isUnclaimed,
    required this.isPending,
    required this.isFrozen,
    required this.colors,
    required this.disableAnimations,
  });

  final bool isClaimed;
  final bool isUnclaimed;
  final bool isPending;
  final bool isFrozen;
  final AppSemanticColors colors;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    if (isPending) {
      return SizedBox(
        width: 32,
        height: 32,
        child: Center(
          child: SpliqoProgressIndicator.compact(
            size: 20,
            color: colors.primaryFg,
          ),
        ),
      );
    }

    final Color bgColor;
    final IconData icon;
    final Color iconColor;

    if (isClaimed) {
      bgColor = isFrozen
          ? colors.successFg.withValues(alpha: 0.72)
          : colors.primaryFg;
      icon = Icons.check_rounded;
      iconColor = AppColors.white;
    } else if (isUnclaimed) {
      bgColor = colors.warningSoftBg;
      icon = Icons.restaurant_rounded;
      iconColor = colors.warningFg;
    } else {
      bgColor = colors.surfaceVariant;
      icon = Icons.add_rounded;
      iconColor = colors.textSecondary;
    }

    return AnimatedContainer(
      duration: disableAnimations
          ? Duration.zero
          : const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      width: 32,
      height: 32,
      decoration: BoxDecoration(color: bgColor, shape: BoxShape.circle),
      child: AnimatedSwitcher(
        duration: disableAnimations
            ? Duration.zero
            : const Duration(milliseconds: 180),
        transitionBuilder: (child, anim) => ScaleTransition(
          scale: anim,
          child: FadeTransition(opacity: anim, child: child),
        ),
        child: Icon(icon, key: ValueKey(icon), size: 17, color: iconColor),
      ),
    );
  }
}
