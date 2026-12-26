import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

/// Connection states for real-time room synchronization.
enum RealtimeConnectionStatus { live, reconnecting, offline }

/// Visual pill widget displaying the table's real-time sync connectivity.
class ConnectionStatusPill extends StatelessWidget {
  const new({
    this.status = RealtimeConnectionStatus.live,
    this.liveLabel,
    this.isWarningTone = false,
    this.onRetry,
    super.key,
  });

  final RealtimeConnectionStatus status;
  final String? liveLabel;
  final bool isWarningTone;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);

    final Color fgColor;
    final Color bgColor;
    final Color borderColor;
    final String label;
    final Widget leading;
    final IconData? actionIcon;

    switch (status) {
      case RealtimeConnectionStatus.live:
        fgColor = isWarningTone ? colors.warningFg : colors.successFg;
        bgColor = isWarningTone ? colors.warningSoftBg : colors.successSoftBg;
        borderColor = isWarningTone
            ? colors.warningBorder
            : colors.successBorder;
        label = liveLabel ?? 'Live Sync';
        actionIcon = null;
        leading = SizedBox(
          key: const ValueKey('conn_live'),
          width: 12,
          height: 12,
          child: Stack(
            alignment: Alignment.center,
            children: [
              DecoratedBox(
                decoration: BoxDecoration(
                  color: fgColor.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                ),
                child: const SizedBox(width: 12, height: 12),
              ),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: fgColor,
                  shape: BoxShape.circle,
                ),
                child: const SizedBox(width: 6, height: 6),
              ),
            ],
          ),
        );
      case RealtimeConnectionStatus.reconnecting:
        fgColor = colors.warningFg;
        bgColor = colors.warningSoftBg;
        borderColor = colors.warningBorder;
        label = 'Reconnecting...';
        actionIcon = null;
        leading = SpliqoProgressIndicator.compact(
          key: const ValueKey('conn_reconnecting'),
          size: 12,
          strokeWidth: 1.8,
          color: fgColor,
        );
      case RealtimeConnectionStatus.offline:
        fgColor = colors.errorFg;
        bgColor = colors.errorSoftBg;
        borderColor = colors.errorBorder;
        label = 'Offline';
        actionIcon = Icons.refresh_rounded;
        leading = Icon(
          Icons.cloud_off_rounded,
          key: const ValueKey('conn_offline'),
          size: 12,
          color: fgColor,
        );
    }

    final animDuration = disableAnimations
        ? Duration.zero
        : const Duration(milliseconds: 220);

    final content = AnimatedContainer(
      duration: animDuration,
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.sm + 2,
        vertical: AppSpacing.xs,
      ),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: AppRadius.roundedFull,
        border: Border.all(color: borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSwitcher(duration: animDuration, child: leading),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fgColor,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (actionIcon != null) ...[
            const SizedBox(width: AppSpacing.xs),
            Icon(actionIcon, size: 12, color: fgColor),
          ],
        ],
      ),
    );

    if (status == RealtimeConnectionStatus.offline && onRetry != null) {
      return InkWell(
        onTap: onRetry,
        borderRadius: AppRadius.roundedFull,
        child: content,
      );
    }

    return content;
  }
}
