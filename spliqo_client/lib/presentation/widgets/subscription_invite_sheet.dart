import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_qr_code.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/state/subscription_providers.dart';

/// Modal bottom sheet displaying a branded Spliqo QR code and shareable deep
/// link backed by a 256-bit cryptographic invite token for a subscription.
class SubscriptionInviteSheet extends ConsumerStatefulWidget {
  const new({
    required this.templateId,
    required this.title,
    required this.hostName,
    this.memberCount = 1,
    super.key,
  });

  final String templateId;
  final String title;
  final String hostName;
  final int memberCount;

  static Future<void> show(
    BuildContext context, {
    required String templateId,
    required String title,
    required String hostName,
    int memberCount = 1,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SubscriptionInviteSheet(
        templateId: templateId,
        title: title,
        hostName: hostName,
        memberCount: memberCount,
      ),
    );
  }

  @override
  ConsumerState<SubscriptionInviteSheet> createState() =>
      _SubscriptionInviteSheetState();
}

class _SubscriptionInviteSheetState
    extends ConsumerState<SubscriptionInviteSheet> {
  String? _token;
  bool _isLoading = true;
  bool _isResetting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_createInvite());
  }

  Future<void> _createInvite({bool revokePrevious = false}) async {
    setState(() {
      _error = null;
      if (revokePrevious) {
        _isResetting = true;
      } else {
        _isLoading = true;
      }
    });
    try {
      final result = await ref
          .read(subscriptionRepositoryProvider)
          .createTemplateInvite(
            templateId: widget.templateId,
            revokePrevious: revokePrevious,
          );
      if (!mounted) {
        return;
      }
      setState(() {
        _token = result.inviteToken;
        _isLoading = false;
        _isResetting = false;
      });
      if (revokePrevious) {
        SpliqoToast.success(context, 'New QR code & invite link ready.');
      }
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
        _isResetting = false;
        _error = 'Could not generate invite QR right now. Please try again.';
      });
    }
  }

  String? get _inviteUrl => _token == null
      ? null
      : SpliqoInviteLink.buildSubscriptionDeepLink(_token!);

  Future<void> _copyLink() async {
    final url = _inviteUrl;
    if (url == null) {
      return;
    }
    unawaited(HapticFeedbackService.lightImpact());
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) {
      SpliqoToast.success(context, 'Subscription invite link copied.');
    }
  }

  Future<void> _shareLink() async {
    final url = _inviteUrl;
    if (url == null) {
      return;
    }
    unawaited(HapticFeedbackService.lightImpact());
    final message = SpliqoInviteLink.buildSubscriptionShareMessage(
      hostName: widget.hostName,
      title: widget.title,
      inviteUrl: url,
    );
    await SharePlus.instance.share(ShareParams(text: message));
  }

  Future<void> _confirmReset() async {
    final colors = AppSemanticColors.of(context);
    final confirmed = await showSpliqoDialog<bool>(
      context: context,
      builder: (dialogCtx) => SpliqoDialog(
        title: 'Reset QR code & link?',
        icon: Icons.refresh_rounded,
        iconColor: colors.errorFg,
        iconBgColor: colors.errorSoftBg,
        iconBorderColor: colors.errorBorder,
        content: const Text(
          'The current invite link stops working immediately. Existing members stay in this subscription.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogCtx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogCtx).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: colors.errorFg,
              foregroundColor: AppColors.white,
            ),
            child: const Text('Reset Link'),
          ),
        ],
      ),
    );
    if ((confirmed ?? false) && mounted) {
      await _createInvite(revokePrevious: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final inviteUrl = _inviteUrl;

    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.9,
        ),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
          border: Border.all(color: colors.border),
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.lg,
            AppSpacing.sm,
            AppSpacing.lg,
            AppSpacing.lg,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colors.borderStrong,
                    borderRadius: AppRadius.roundedFull,
                  ),
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: colors.primarySoftBg,
                      borderRadius: AppRadius.roundedMd,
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
                          'Invite to Subscription',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                'Friends can scan this QR code with Spliqo or open the invite link to join this recurring split.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.textSecondary,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              if (_isLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 48),
                  child: Center(child: SpliqoProgressIndicator(size: 32)),
                )
              else if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Column(
                    children: [
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.errorFg,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: AppSpacing.sm),
                      OutlinedButton.icon(
                        onPressed: () => unawaited(_createInvite()),
                        icon: const Icon(Icons.refresh_rounded),
                        label: const Text('Retry'),
                      ),
                    ],
                  ),
                )
              else if (inviteUrl != null) ...[
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      borderRadius: AppRadius.roundedLg,
                      border: Border.all(color: colors.border),
                    ),
                    child: SpliqoQrCode(data: inviteUrl, size: 200),
                  ),
                ),
                const SizedBox(height: AppSpacing.sm + 4),
                Center(
                  child: SubscriptionStatusPill(
                    label:
                        '${widget.memberCount} ${widget.memberCount == 1 ? 'member' : 'members'} in plan',
                    bg: colors.primarySoftBg,
                    fg: colors.primaryFg,
                    borderColor: colors.primaryBorder,
                    icon: Icons.groups_rounded,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => unawaited(_copyLink()),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedMd,
                          ),
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text(
                          'Copy Link',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => unawaited(_shareLink()),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: colors.actionPrimaryBg,
                          foregroundColor: AppColors.white,
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedMd,
                          ),
                        ),
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text(
                          'Share Invite',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.xs + 2),
                TextButton.icon(
                  onPressed: _isResetting
                      ? null
                      : () => unawaited(_confirmReset()),
                  icon: _isResetting
                      ? const SpliqoProgressIndicator.compact(size: 16)
                      : const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(_isResetting ? 'Resetting…' : 'Reset QR & Link'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
