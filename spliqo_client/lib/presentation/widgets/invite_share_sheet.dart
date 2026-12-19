import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/router/route_paths.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/presentation/screens/active_room_screen.dart';
import 'package:spliqo/presentation/widgets/spliqo_qr_code.dart';

/// Modal bottom sheet presented to the host upon session activation,
/// providing one-tap link sharing, native share sheet, and branded Spliqo QR code.
class InviteShareSheet extends StatelessWidget {
  const new({
    required this.sessionId,
    required this.roomCode,
    this.sessionTitle = 'Split Session',
    super.key,
  });

  final String sessionId;
  final String roomCode;
  final String sessionTitle;

  String get _inviteUrl {
    final validCode = SpliqoInviteLink.extractCode(roomCode);
    if (validCode != null) {
      return SpliqoInviteLink.buildDeepLink(validCode);
    }
    return Uri(
      scheme: SpliqoInviteLink.scheme,
      host: SpliqoInviteLink.host,
      pathSegments: [roomCode.trim()],
    ).toString();
  }

  static Future<void> show(
    BuildContext context, {
    required String sessionId,
    required String roomCode,
    String sessionTitle = 'Split Session',
  }) {
    return showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => InviteShareSheet(
        sessionId: sessionId,
        roomCode: roomCode,
        sessionTitle: sessionTitle,
      ),
    );
  }

  void _copyToClipboard(BuildContext context, String text, String message) {
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    unawaited(HapticFeedback.lightImpact());
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), duration: const Duration(seconds: 2)),
    );
  }

  Future<void> _shareInvite() async {
    final text =
        'Join our split "$sessionTitle" on Spliqo!\n'
        'Code: $roomCode\n'
        'Link: $_inviteUrl';
    await SharePlus.instance.share(
      ShareParams(text: text, subject: 'Spliqo Split Invite: $sessionTitle'),
    );
  }

  void _enterRoom(BuildContext context) {
    Navigator.of(context).pop();
    if (GoRouter.maybeOf(context) != null) {
      unawaited(context.push(AppRoutes.room(sessionId)));
    } else {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ActiveRoomScreen(sessionId: sessionId),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bottomPadding = MediaQuery.paddingOf(context).bottom + AppSpacing.lg;

    return Container(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.lg,
        AppSpacing.lg,
        bottomPadding,
      ),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.xl),
        ),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle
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

            // Title & Subtitle
            Text(
              'Invite Friends to Split',
              textAlign: TextAlign.center,
              style: theme.textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              'Friends can scan this QR code with any camera or enter the code to join.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.textSecondary,
              ),
            ),
            const SizedBox(height: AppSpacing.lg),

            // Branded Spliqo QR Code Card
            Center(
              child: Container(
                padding: const EdgeInsets.all(AppSpacing.sm + 4),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: AppRadius.roundedLg,
                  boxShadow: isDark ? null : AppShadows.softCard,
                  border: Border.all(color: colors.border),
                ),
                child: Column(
                  children: [
                    SpliqoQrCode(
                      data: _inviteUrl,
                      size: 184,
                      semanticsLabel: 'Spliqo QR code to join split $roomCode',
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      'Scan to join split',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: colors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: AppSpacing.lg),

            // Invite Code Display Card
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm,
              ),
              decoration: BoxDecoration(
                color: colors.primarySoftBg,
                borderRadius: AppRadius.roundedMd,
                border: Border.all(color: colors.primaryBorder),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.tag_rounded, color: colors.primaryFg, size: 20),
                  const SizedBox(width: AppSpacing.xs),
                  Flexible(
                    child: Text(
                      'Code: $roomCode',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.5,
                        color: colors.primaryFg,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.sm),
                  IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    color: colors.primaryFg,
                    tooltip: 'Copy Invite Code',
                    onPressed: () => _copyToClipboard(
                      context,
                      roomCode,
                      'Invite code copied to clipboard!',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.md),

            // Share Actions Row
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _copyToClipboard(
                      context,
                      _inviteUrl,
                      'Invite link copied to clipboard!',
                    ),
                    icon: const Icon(Icons.link_rounded),
                    label: const Text('Copy Link'),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => unawaited(_shareInvite()),
                    icon: const Icon(Icons.share_rounded),
                    label: const Text('Share'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),

            // Go to Session Button
            ElevatedButton(
              onPressed: () => _enterRoom(context),
              style: ElevatedButton.styleFrom(
                minimumSize: const Size.fromHeight(52),
              ),
              child: const Text('Enter Live Split'),
            ),
          ],
        ),
      ),
    );
  }
}
