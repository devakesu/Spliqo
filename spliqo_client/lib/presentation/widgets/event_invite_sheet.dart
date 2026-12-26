// DEFERRED: Events & Group Trips is marked Coming Soon and gated behind eventsFeatureEnabledProvider.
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
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_qr_code.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/event_providers.dart';

/// QR & shareable deep-link sheet for inviting friends to a Multi-Expense Event.
class EventInviteSheet extends ConsumerStatefulWidget {
  const new({required this.eventId, required this.eventTitle, super.key});

  final String eventId;
  final String eventTitle;

  static Future<void> show(
    BuildContext context, {
    required String eventId,
    required String eventTitle,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) =>
          EventInviteSheet(eventId: eventId, eventTitle: eventTitle),
    );
  }

  @override
  ConsumerState<EventInviteSheet> createState() => _EventInviteSheetState();
}

class _EventInviteSheetState extends ConsumerState<EventInviteSheet> {
  String? _deepLink;
  String? _error;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_mintInvite());
  }

  Future<void> _mintInvite() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final invite = await ref
          .read(eventRepositoryProvider)
          .createInvite(widget.eventId);
      if (!mounted) {
        return;
      }
      setState(() {
        _deepLink = SpliqoInviteLink.buildEventDeepLink(invite.token);
        _isLoading = false;
      });
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _error = 'Could not generate invite link right now.';
        _isLoading = false;
      });
    }
  }

  Future<void> _copyLink() async {
    final link = _deepLink;
    if (link == null) {
      return;
    }
    await Clipboard.setData(ClipboardData(text: link));
    unawaited(HapticFeedbackService.selection());
    if (mounted) {
      SpliqoToast.success(context, 'Event invite link copied.');
    }
  }

  Future<void> _shareLink() async {
    final link = _deepLink;
    if (link == null) {
      return;
    }
    final hostName = ref.read(authNotifierProvider).user?.displayName ?? 'Host';
    final msg = SpliqoInviteLink.buildEventShareMessage(
      hostName: hostName,
      title: widget.eventTitle,
      inviteUrl: link,
    );
    await SharePlus.instance.share(ShareParams(text: msg));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return SafeArea(
      child: Container(
        margin: const EdgeInsets.all(AppSpacing.md),
        padding: const EdgeInsets.all(AppSpacing.lg),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: AppRadius.roundedXl,
          border: Border.all(color: colors.border),
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: colors.dragHandle,
                  borderRadius: AppRadius.roundedFull,
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.berrySoftBg,
                      borderRadius: AppRadius.roundedMd,
                    ),
                    child: Icon(
                      Icons.qr_code_2_rounded,
                      color: colors.berryFg,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm + 4),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Invite to ${widget.eventTitle}',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          'Friends can scan or open the link to join this event.',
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
                    style: IconButton.styleFrom(
                      minimumSize: const Size(48, 48),
                    ),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.lg),
              if (_isLoading)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacing.xl),
                  child: SpliqoProgressIndicator(color: colors.berryFg),
                )
              else if (_error != null)
                Column(
                  children: [
                    Text(
                      _error!,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.errorFg,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    TextButton(
                      onPressed: _mintInvite,
                      child: const Text('Retry'),
                    ),
                  ],
                )
              else if (_deepLink != null) ...[
                Container(
                  padding: const EdgeInsets.all(AppSpacing.md),
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: AppRadius.roundedLg,
                    border: Border.all(color: colors.border),
                  ),
                  child: SpliqoQrCode(data: _deepLink!, size: 200),
                ),
                const SizedBox(height: AppSpacing.md),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _copyLink,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedLg,
                          ),
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 18),
                        label: const Text('Copy Link'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _shareLink,
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: colors.actionBerryBg,
                          foregroundColor: AppColors.white,
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedLg,
                          ),
                        ),
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('Share'),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
