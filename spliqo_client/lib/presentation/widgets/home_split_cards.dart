import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/domain/models/event_ticket_models.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Card representing an active, reviewing, or settling split on Home and
/// the full Active Splits list screen.
class HomeActiveSplitCard extends StatelessWidget {
  const new({
    required this.summary,
    required this.colors,
    required this.onTap,
    super.key,
  });

  final ActiveSessionSummary summary;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final session = summary.session;
    final terms = SessionTerminology(session.category);
    final isTravel = terms.isTravel;
    final isSubscription = session.category.isSubscription;
    final leadingIcon = resolveHomeSessionIcon(session);
    final isUnacceptedInvite = !summary.isHost && !summary.myAccepted;
    final isReviewing = session.status == SessionStatus.reviewing;
    final isFinalized = summary.isFinalized;
    final needsAttention =
        isUnacceptedInvite ||
        (isFinalized
            ? (summary.isHost
                  ? summary.pendingConfirmationCount > 0
                  : summary.myPayStatus == PayStatus.pending)
            : isReviewing);

    final Color statusBg;
    final Color statusFg;
    final Color iconBg;
    final Color borderColor;
    final String statusLabel;
    final String progressCopy;

    if (isUnacceptedInvite) {
      statusBg = colors.warningBadgeBg;
      statusFg = colors.warningFg;
      iconBg = colors.warningSoftBg;
      borderColor = colors.warningBorder;
      statusLabel = AppStrings.activeSplitNotAcceptedPill;
      progressCopy = summary.myAssignedItemNames.isNotEmpty
          ? summary.myAssignedItemNames.join(', ')
          : 'Tap to review & accept';
    } else if (isFinalized) {
      if (summary.isHost) {
        if (summary.pendingConfirmationCount > 0) {
          statusBg = colors.warningBadgeBg;
          statusFg = colors.warningFg;
          iconBg = colors.warningSoftBg;
          borderColor = colors.warningBorder;
          statusLabel = AppStrings.activeSplitConfirmPill;
          progressCopy =
              '${summary.pendingConfirmationCount} awaiting confirmation';
        } else {
          statusBg = colors.infoSoftBg;
          statusFg = colors.infoFg;
          iconBg = colors.infoSoftBg;
          borderColor = colors.infoBorder;
          statusLabel = AppStrings.activeSplitSettlingPill;
          progressCopy = '${summary.unsettledCount} remaining to settle';
        }
      } else if (summary.myPayStatus == PayStatus.pending) {
        statusBg = colors.warningBadgeBg;
        statusFg = colors.warningFg;
        iconBg = colors.warningSoftBg;
        borderColor = colors.warningBorder;
        statusLabel = AppStrings.activeSplitPendingPill;
        progressCopy = 'Waiting for host to confirm';
      } else {
        statusBg = isSubscription ? colors.primarySoftBg : colors.infoSoftBg;
        statusFg = isSubscription ? colors.primaryFg : colors.infoFg;
        iconBg = isSubscription ? colors.primarySoftBg : colors.infoSoftBg;
        borderColor = isSubscription ? colors.primaryBorder : colors.infoBorder;
        statusLabel = AppStrings.activeSplitSettlingPill;
        progressCopy = 'Payment pending';
      }
    } else if (isReviewing) {
      statusBg = colors.warningBadgeBg;
      statusFg = colors.warningFg;
      iconBg = colors.warningSoftBg;
      borderColor = colors.warningBorder;
      statusLabel = AppStrings.activeSplitReviewingPill;
      progressCopy =
          '${summary.participantCount} joined · '
          '${summary.completedCount}/${summary.participantCount} done';
    } else {
      statusBg = isTravel ? colors.infoSoftBg : colors.successBadgeBg;
      statusFg = isTravel ? colors.infoFg : colors.successFg;
      iconBg = isTravel ? colors.infoSoftBg : colors.primarySoftBg;
      borderColor = needsAttention
          ? colors.warningBorder
          : (isTravel ? colors.infoBorder : colors.primaryBorder);
      statusLabel = AppStrings.activeSplitLivePill;
      progressCopy =
          '${summary.participantCount} joined · '
          '${summary.completedCount}/${summary.participantCount} done';
    }

    final roleLabel = summary.isHost
        ? AppStrings.activeSplitHostBadge
        : AppStrings.activeSplitJoinedBadge;

    return Semantics(
      button: true,
      label:
          '${session.title}, $statusLabel, '
          '${CurrencyFormatter.formatPaise(session.totalPaise)}',
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: borderColor),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedLg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 6,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: iconBg,
                      borderRadius: AppRadius.roundedSm,
                    ),
                    child: Icon(leadingIcon, size: 20, color: statusFg),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          session.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs + 2),
                        Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: AppSpacing.xxs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs + 2,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: statusBg,
                                borderRadius: AppRadius.roundedFull,
                              ),
                              child: Text(
                                statusLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: statusFg,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 10,
                                ),
                              ),
                            ),
                            if (!isSubscription || summary.isHost)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.xs + 2,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surfaceVariant,
                                  borderRadius: AppRadius.roundedFull,
                                ),
                                child: Text(
                                  roleLabel,
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: colors.textSecondary,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                            Text(
                              progressCopy,
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.textMuted,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    CurrencyFormatter.formatPaise(session.totalPaise),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xs),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: colors.textMuted,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Card representing a saved host-only draft split on Home and the full Draft
/// Splits list screen.
class HomeDraftSplitCard extends StatelessWidget {
  const new({
    required this.draft,
    required this.isLoading,
    required this.colors,
    required this.onTap,
    super.key,
  });

  final SessionModel draft;
  final bool isLoading;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final terms = SessionTerminology(draft.category);
    final isTravel = terms.isTravel;
    final isSubscription = draft.category.isSubscription;
    final needsBill =
        isSubscription && draft.templateId != null && draft.totalPaise == 0;
    final updatedLabel = formatRelativeUpdated(
      draft.updatedAt ?? draft.createdAt,
    );

    return Semantics(
      button: true,
      label:
          '${draft.title}, ${AppStrings.foodBillDraftBadge}, '
          '${CurrencyFormatter.formatPaise(draft.totalPaise)}',
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedLg,
          side: BorderSide(color: colors.border),
        ),
        child: InkWell(
          onTap: isLoading ? null : onTap,
          borderRadius: AppRadius.roundedLg,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 6,
                vertical: AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: isSubscription
                          ? colors.primarySoftBg
                          : (isTravel
                                ? colors.infoSoftBg
                                : colors.secondarySoftBg),
                      borderRadius: AppRadius.roundedSm,
                    ),
                    child: Icon(
                      resolveHomeSessionIcon(draft),
                      size: 20,
                      color: isSubscription
                          ? colors.primaryFg
                          : (isTravel ? colors.infoFg : colors.secondaryFg),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          draft.title,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xxs + 1),
                        Wrap(
                          spacing: AppSpacing.xs + 2,
                          runSpacing: AppSpacing.xxs,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppSpacing.xs + 2,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: colors.warningBadgeBg,
                                borderRadius: AppRadius.roundedFull,
                              ),
                              child: Text(
                                AppStrings.foodBillDraftBadge,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.warningFg,
                                  fontWeight: FontWeight.w800,
                                  fontSize: 10,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                            if (needsBill)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppSpacing.xs + 2,
                                  vertical: 1,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.infoSoftBg,
                                  borderRadius: AppRadius.roundedFull,
                                  border: Border.all(color: colors.infoBorder),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.document_scanner_rounded,
                                      size: 10,
                                      color: colors.infoFg,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      'BILL NEEDED',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: colors.infoFg,
                                            fontWeight: FontWeight.w800,
                                            fontSize: 10,
                                            letterSpacing: 0.4,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            if (updatedLabel != null)
                              Text(
                                updatedLabel,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: colors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  Text(
                    CurrencyFormatter.formatPaise(draft.totalPaise),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  SizedBox(
                    width: isLoading ? AppSpacing.sm + 4 : AppSpacing.xs,
                  ),
                  if (isLoading)
                    SpliqoProgressIndicator.compact(
                      size: 18,
                      color: colors.primaryFg,
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 20,
                      color: colors.textMuted,
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Resolves the distinct category/sub-category icon for Home split cards.
IconData resolveHomeSessionIcon(SessionModel session) {
  switch (session.category) {
    case SessionCategory.food:
      return Icons.restaurant_rounded;
    case SessionCategory.travelTransit:
      return switch (session.billMetadata['transit_type']) {
        'train' => Icons.train_rounded,
        'bus_metro' => Icons.directions_bus_rounded,
        _ => Icons.directions_transit_rounded,
      };
    case SessionCategory.travelRide:
      return switch (session.billMetadata['vehicle_type']) {
        'self_drive' => Icons.directions_car_rounded,
        _ => Icons.local_taxi_rounded,
      };
    case SessionCategory.otherPurchase:
      return casualPurchaseIcon(session.billMetadata['icon_key']);
    case SessionCategory.otherTicket:
      return eventKindIcon(session.billMetadata['event_kind']);
    case SessionCategory.subscription:
      final explicitKey = session.billMetadata['icon_key']?.trim();
      if (explicitKey != null && explicitKey.isNotEmpty) {
        return subscriptionIconForKey(explicitKey);
      }
      final lower = session.title.toLowerCase();
      if (lower.contains('gas')) {
        return subscriptionIconForKey('gas');
      }
      if (lower.contains('electric') ||
          lower.contains('kseb') ||
          lower.contains('bescom') ||
          lower.contains('power')) {
        return subscriptionIconForKey('electricity');
      }
      if (lower.contains('water')) {
        return subscriptionIconForKey('water');
      }
      if (lower.contains('wifi') ||
          lower.contains('broadband') ||
          lower.contains('internet')) {
        return subscriptionIconForKey('wifi');
      }
      if (lower.contains('netflix') ||
          lower.contains('prime') ||
          lower.contains('hotstar') ||
          lower.contains('youtube') ||
          lower.contains('stream')) {
        return subscriptionIconForKey('streaming');
      }
      if (lower.contains('spotify') ||
          lower.contains('music') ||
          lower.contains('apple')) {
        return subscriptionIconForKey('music');
      }
      if (lower.contains('rent') ||
          lower.contains('flat') ||
          lower.contains('house')) {
        return subscriptionIconForKey('rent');
      }
      if (lower.contains('cloud') ||
          lower.contains('icloud') ||
          lower.contains('drive')) {
        return subscriptionIconForKey('cloud');
      }
      if (lower.contains('gym') || lower.contains('fit')) {
        return subscriptionIconForKey('gym');
      }
      return subscriptionIconForKey('subscription');
  }
}

/// Formats a session update timestamp as a compact relative label.
String? formatRelativeUpdated(DateTime? timestamp) {
  if (timestamp == null) {
    return null;
  }
  final diff = DateTime.now().difference(timestamp.toLocal());
  if (diff.isNegative || diff.inMinutes < 1) {
    return 'Just now';
  }
  if (diff.inMinutes < 60) {
    return '${diff.inMinutes}m ago';
  }
  if (diff.inHours < 24) {
    return '${diff.inHours}h ago';
  }
  if (diff.inDays == 1) {
    return 'Yesterday';
  }
  if (diff.inDays < 7) {
    return '${diff.inDays}d ago';
  }
  final local = timestamp.toLocal();
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  return '${local.day} ${months[local.month - 1]}';
}
