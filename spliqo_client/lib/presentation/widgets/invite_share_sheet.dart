import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/participant_avatar.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_qr_code.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/session_providers.dart';

/// Live modal bottom sheet presenting the branded Spliqo QR code backed by a
/// strict 256-bit cryptographic invite token, with real-time joined count and
/// participant avatars directly underneath.
class InviteShareSheet extends ConsumerStatefulWidget {
  const new({
    required this.sessionId,
    required this.sessionTitle,
    this.isInitialLaunch = false,
    this.isTravel = false,
    this.isRide = false,
    this.initialInvite,
    this.onInviteCreated,
    super.key,
  });

  final String sessionId;
  final String sessionTitle;
  final bool isInitialLaunch;
  final bool isTravel;
  final bool isRide;
  final SessionInviteModel? initialInvite;
  final ValueChanged<SessionInviteModel>? onInviteCreated;

  static Future<void> show(
    BuildContext context, {
    required String sessionId,
    required String sessionTitle,
    bool isInitialLaunch = false,
    bool isTravel = false,
    bool isRide = false,
    SessionInviteModel? initialInvite,
    ValueChanged<SessionInviteModel>? onInviteCreated,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InviteShareSheet(
        sessionId: sessionId,
        sessionTitle: sessionTitle,
        isInitialLaunch: isInitialLaunch,
        isTravel: isTravel,
        isRide: isRide,
        initialInvite: initialInvite,
        onInviteCreated: onInviteCreated,
      ),
    );
  }

  @override
  ConsumerState<InviteShareSheet> createState() => _InviteShareSheetState();
}

class _InviteShareSheetState extends ConsumerState<InviteShareSheet> {
  String? _localError;
  bool _isResetting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        return;
      }
      final notifier = ref.read(sessionRoomProvider(widget.sessionId).notifier);
      final seeded = widget.initialInvite;
      if (seeded != null) {
        notifier.setInitialInvite(seeded);
      }
      final currentInvite = ref
          .read(sessionRoomProvider(widget.sessionId))
          .activeInvite;
      if (currentInvite == null) {
        unawaited(_loadInvite());
      }
    });
  }

  Future<void> _loadInvite({bool revokePrevious = false}) async {
    if (_isResetting) {
      return;
    }
    setState(() {
      _localError = null;
      if (revokePrevious) {
        _isResetting = true;
      }
    });
    final invite = await ref
        .read(sessionRoomProvider(widget.sessionId).notifier)
        .ensureInvite(revokePrevious: revokePrevious);
    if (!mounted) {
      return;
    }
    if (invite != null) {
      widget.onInviteCreated?.call(invite);
    }
    setState(() {
      _isResetting = false;
      if (invite == null) {
        _localError = AppStrings.inviteLoadError;
      }
    });
    if (revokePrevious && invite != null) {
      unawaited(HapticFeedbackService.impact());
      SpliqoToast.success(context, AppStrings.inviteResetSuccess);
    }
  }

  String _inviteUrlFor(SessionInviteModel invite) {
    return SpliqoInviteLink.buildDeepLink(invite.inviteToken);
  }

  void _copyLink(String url) {
    unawaited(Clipboard.setData(ClipboardData(text: url)));
    unawaited(HapticFeedback.lightImpact());
    SpliqoToast.success(context, AppStrings.inviteLinkCopied);
  }

  Future<void> _shareInvite(String url, {required String hostName}) async {
    final text = SpliqoInviteLink.buildShareMessage(
      hostName: hostName,
      sessionTitle: widget.sessionTitle,
      inviteUrl: url,
    );
    await SharePlus.instance.share(
      ShareParams(
        text: text,
        subject: 'Spliqo Split Invite: ${widget.sessionTitle}',
      ),
    );
  }

  Future<void> _confirmResetInvite() async {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedXl,
          side: BorderSide(color: colors.border),
        ),
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: colors.warningSoftBg,
                borderRadius: AppRadius.roundedSm,
                border: Border.all(color: colors.warningBorder),
              ),
              child: Icon(
                Icons.refresh_rounded,
                color: colors.warningFg,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpacing.sm + 2),
            Expanded(
              child: Text(
                AppStrings.inviteResetTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          AppStrings.inviteResetMessage,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: colors.textSecondary,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text(AppStrings.foodBillCancelCTA),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.warningFg,
              foregroundColor: AppColors.white,
            ),
            child: const Text(AppStrings.inviteResetConfirmCTA),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _loadInvite(revokePrevious: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final roomState = ref.watch(sessionRoomProvider(widget.sessionId));
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final bottomPadding = MediaQuery.paddingOf(context).bottom + AppSpacing.lg;

    final invite = roomState.activeInvite;
    final inviteUrl = invite != null ? _inviteUrlFor(invite) : null;
    final participants = roomState.participants;
    final totalJoined = participants.length;
    final completedCount = roomState.completedParticipantsCount;

    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.sm + 4,
        AppSpacing.lg,
        bottomPadding,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.xl),
        ),
        border: Border(top: BorderSide(color: colors.border)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Drag Handle
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.dragHandle,
                  borderRadius: AppRadius.roundedFull,
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Header Lockup
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: colors.primarySoftBg,
                    borderRadius: AppRadius.roundedSm,
                    border: Border.all(color: colors.primaryBorder),
                  ),
                  child: Icon(
                    Icons.qr_code_2_rounded,
                    color: colors.primaryFg,
                    size: 22,
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        AppStrings.inviteSheetTitle,
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.sessionTitle,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: colors.primaryFg,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs + 4),
            Text(
              widget.isRide
                  ? 'Friends can scan this QR code with Spliqo to join the ride and pick where they boarded and dropped off.'
                  : (widget.isTravel
                        ? 'Friends can scan this QR code with Spliqo to join the trip, pick their ticket, or wait while you assign.'
                        : AppStrings.inviteSheetSubtitle),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
                height: 1.35,
              ),
            ),
            const SizedBox(height: AppSpacing.md + 4),

            // Branded QR Card
            Center(
              child: Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: colors.surfaceVariant,
                  borderRadius: AppRadius.roundedXl,
                  border: Border.all(color: colors.primaryBorder),
                  boxShadow: isDark ? null : AppShadows.softCard,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (inviteUrl != null && !roomState.isInviteLoading)
                      SpliqoQrCode(
                        key: const ValueKey('invite_qr_code'),
                        data: inviteUrl,
                        size: 204,
                        semanticsLabel:
                            'Spliqo QR code to join ${widget.sessionTitle}',
                      )
                    else if (_localError != null && !roomState.isInviteLoading)
                      SizedBox(
                        width: 204,
                        height: 204,
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              color: colors.errorFg,
                              size: 32,
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            Text(
                              _localError!,
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.errorFg,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm),
                            OutlinedButton.icon(
                              onPressed: () => unawaited(_loadInvite()),
                              icon: const Icon(Icons.refresh_rounded, size: 18),
                              label: const Text(
                                AppStrings.foodBillSyncRetryCTA,
                              ),
                            ),
                          ],
                        ),
                      )
                    else
                      SizedBox(
                        width: 204,
                        height: 204,
                        child: Center(
                          child: SpliqoProgressIndicator(
                            size: 38,
                            color: colors.primaryFg,
                          ),
                        ),
                      ),
                    const SizedBox(height: AppSpacing.sm + 2),
                  ],
                ),
              ),
            ),

            const SizedBox(height: AppSpacing.md),

            // Live Joined Counter & Animated Avatar Strip directly below QR
            Container(
              key: const ValueKey('invite_live_joined_card'),
              padding: const EdgeInsets.all(AppSpacing.sm + 6),
              decoration: BoxDecoration(
                color: colors.successSoftBg,
                borderRadius: AppRadius.roundedLg,
                border: Border.all(color: colors.successBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      _LivePulseDot(
                        color: colors.successFg,
                        animate: !disableAnimations,
                      ),
                      const SizedBox(width: AppSpacing.xs + 4),
                      Text(
                        '$totalJoined joined',
                        key: const ValueKey('invite_joined_count'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: Text(
                          totalJoined <= 1
                              ? AppStrings.inviteWaitingSubtitle
                              : '$completedCount/$totalJoined done selecting',
                          textAlign: TextAlign.end,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: colors.successFg,
                            fontWeight: FontWeight.w700,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (participants.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.sm),
                    Wrap(
                      spacing: AppSpacing.xs + 2,
                      runSpacing: AppSpacing.xs + 2,
                      children: [
                        for (final p in participants)
                          _JoinedAvatarChip(
                            key: ValueKey('invite_avatar_${p.id}'),
                            participant: p,
                            isCurrentUser:
                                p.id == roomState.currentParticipantId,
                            colors: colors,
                            disableAnimations: disableAnimations,
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            const SizedBox(height: AppSpacing.md),

            // Share Actions Row (2 distinct semantic tonal colors)
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('invite_copy_link_btn'),
                    onPressed: inviteUrl == null
                        ? null
                        : () => _copyLink(inviteUrl),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: colors.infoSoftBg,
                      foregroundColor: colors.infoFg,
                      shape: RoundedRectangleBorder(
                        borderRadius: AppRadius.roundedMd,
                        side: BorderSide(color: colors.infoBorder),
                      ),
                    ),
                    icon: const Icon(Icons.link_rounded, size: 18),
                    label: const Text(
                      AppStrings.inviteCopyLinkCTA,
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const ValueKey('invite_share_btn'),
                    onPressed: inviteUrl == null
                        ? null
                        : () => unawaited(
                            _shareInvite(
                              inviteUrl,
                              hostName: roomState.hostDisplayName,
                            ),
                          ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: colors.secondarySoftBg,
                      foregroundColor: colors.secondaryFg,
                      shape: RoundedRectangleBorder(
                        borderRadius: AppRadius.roundedMd,
                        side: BorderSide(color: colors.secondaryBorder),
                      ),
                    ),
                    icon: const Icon(Icons.share_rounded, size: 18),
                    label: const Text(
                      AppStrings.inviteShareCTA,
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ],
            ),

            // Host-only Reset QR & Link control
            if (roomState.isHost &&
                roomState.session?.status == SessionStatus.active) ...[
              const SizedBox(height: AppSpacing.xs),
              Center(
                child: TextButton.icon(
                  key: const ValueKey('invite_reset_link_btn'),
                  onPressed: _isResetting || roomState.isInviteLoading
                      ? null
                      : () => unawaited(_confirmResetInvite()),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 48),
                    foregroundColor: colors.textSecondary,
                  ),
                  icon: const Icon(Icons.autorenew_rounded, size: 18),
                  label: Text(
                    _isResetting
                        ? AppStrings.inviteResettingCTA
                        : AppStrings.inviteResetCTA,
                  ),
                ),
              ),
            ] else
              const SizedBox(height: AppSpacing.md),

            // Primary Dismiss / Enter Claiming CTA
            ElevatedButton.icon(
              key: const ValueKey('invite_start_claiming_btn'),
              onPressed: () => Navigator.of(context).pop(),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              icon: Icon(
                widget.isInitialLaunch
                    ? Icons.checklist_rounded
                    : Icons.arrow_back_rounded,
                size: 20,
              ),
              label: Text(
                widget.isRide
                    ? 'Back to Ride'
                    : (widget.isTravel
                          ? 'Back to Trip'
                          : (widget.isInitialLaunch
                                ? AppStrings.inviteStartClaimingCTA
                                : AppStrings.inviteBackToSplitCTA)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LivePulseDot extends StatefulWidget {
  const new({required this.color, required this.animate});

  final Color color;
  final bool animate;

  @override
  State<_LivePulseDot> createState() => _LivePulseDotState();
}

class _LivePulseDotState extends State<_LivePulseDot>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    if (widget.animate) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      )..repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant _LivePulseDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.animate && _controller != null) {
      _controller!.dispose();
      _controller = null;
    } else if (widget.animate && _controller == null) {
      _controller = AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1400),
      )..repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_controller == null) {
      return Container(
        width: 10,
        height: 10,
        decoration: BoxDecoration(color: widget.color, shape: BoxShape.circle),
      );
    }
    return AnimatedBuilder(
      animation: _controller!,
      builder: (_, _) {
        final t = _controller!.value;
        return Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
            color: widget.color.withValues(alpha: 0.55 + 0.45 * t),
            shape: BoxShape.circle,
          ),
        );
      },
    );
  }
}

class _JoinedAvatarChip extends StatelessWidget {
  const new({
    required this.participant,
    required this.isCurrentUser,
    required this.colors,
    required this.disableAnimations,
    super.key,
  });

  final ParticipantModel participant;
  final bool isCurrentUser;
  final AppSemanticColors colors;
  final bool disableAnimations;

  @override
  Widget build(BuildContext context) {
    final isHost = participant.role == ParticipantRole.host;
    final display = isCurrentUser
        ? '${participant.displayName} (You)'
        : participant.displayName;

    final chip = Container(
      padding: const EdgeInsets.fromLTRB(4, 4, 10, 4),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedFull,
        border: Border.all(
          color: participant.isSelectionCompleted
              ? colors.successBorder
              : colors.border,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ParticipantAvatar(
            seed: participant.avatarSeed,
            displayName: participant.displayName,
            isHost: isHost,
            radius: 12,
          ),
          const SizedBox(width: 6),
          Text(
            display,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: colors.textPrimary,
            ),
          ),
          if (participant.isSelectionCompleted) ...[
            const SizedBox(width: 4),
            Icon(Icons.check_circle_rounded, size: 14, color: colors.successFg),
          ],
        ],
      ),
    );

    if (disableAnimations) {
      return chip;
    }

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0.85, end: 1),
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutBack,
      builder: (_, scale, child) => Transform.scale(scale: scale, child: child),
      child: chip,
    );
  }
}
