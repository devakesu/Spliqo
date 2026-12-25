import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';

/// Modal bottom sheet for sharing and exporting the final settlement breakdown.
///
/// Features:
/// - Formatted summary for WhatsApp and messaging apps.
/// - Native OS share sheet integration via SharePlus.
/// - One-tap copy to clipboard.
class SettlementShareSheet extends StatefulWidget {
  const new({
    required this.session,
    required this.participants,
    required this.settlements,
    this.claims = const <ClaimModel>[],
    super.key,
  });

  final SessionModel session;
  final List<ParticipantModel> participants;
  final List<SettlementModel> settlements;
  final List<ClaimModel> claims;

  static Future<void> show(
    BuildContext context, {
    required SessionModel session,
    required List<ParticipantModel> participants,
    required List<SettlementModel> settlements,
    List<ClaimModel> claims = const <ClaimModel>[],
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SettlementShareSheet(
        session: session,
        participants: participants,
        settlements: settlements,
        claims: claims,
      ),
    );
  }

  @override
  State<SettlementShareSheet> createState() => _SettlementShareSheetState();
}

class _SettlementShareSheetState extends State<SettlementShareSheet> {
  final ScrollController _scrollController = ScrollController();
  bool _isScrollable = false;
  bool _copied = false;
  Timer? _copiedResetTimer;

  SessionModel get session => widget.session;
  List<ParticipantModel> get participants => widget.participants;
  List<SettlementModel> get settlements => widget.settlements;
  List<ClaimModel> get claims => widget.claims;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateScrollable());
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _updateScrollable([ScrollMetrics? metrics]) {
    if (!mounted) {
      return;
    }
    final maxExtent =
        metrics?.maxScrollExtent ??
        (_scrollController.hasClients
            ? _scrollController.position.maxScrollExtent
            : 0.0);
    final canScroll = maxExtent > 1.0;
    if (canScroll != _isScrollable) {
      setState(() => _isScrollable = canScroll);
    }
  }

  String _generateSummaryText() {
    final isTravel = session.category.isTravel;
    final isRide = session.category.isRide;
    final buffer = StringBuffer()
      ..writeln(
        isRide
            ? '🧾 *Spliqo Ride Settlement*'
            : (isTravel
                  ? '🧾 *Spliqo Trip Settlement*'
                  : '🧾 *Spliqo Bill Settlement*'),
      )
      ..writeln('📍 *${session.title}*')
      ..writeln(
        isRide
            ? '💵 Total Ride: ${CurrencyFormatter.formatPaise(session.totalPaise)}'
            : (isTravel
                  ? '💵 Total Trip: ${CurrencyFormatter.formatPaise(session.totalPaise)}'
                  : '💵 Total Bill: ${CurrencyFormatter.formatPaise(session.totalPaise)}'),
      );

    final hostParticipant = participants.cast<ParticipantModel?>().firstWhere(
      (p) => p?.role == ParticipantRole.host,
      orElse: () => null,
    );
    if (hostParticipant != null) {
      buffer.writeln('👑 Host: ${hostParticipant.displayName}');
    }

    buffer
      ..writeln()
      ..writeln('👥 *Individual Shares (Final):*');

    var settledCount = 0;
    var collectedPaise = 0;

    for (final p in participants) {
      final s = settlements.cast<SettlementModel?>().firstWhere(
        (item) => item?.participantId == p.id,
        orElse: () => null,
      );

      final isHost = p.role == ParticipantRole.host;
      final amountPaise = isHost
          ? (session.totalPaise -
                settlements.fold<int>(
                  0,
                  (sum, st) => st.participantId != p.id
                      ? sum + (st.finalAmountPaise ?? 0)
                      : sum,
                ))
          : (s?.finalAmountPaise ?? 0);

      final isSettled = isHost || s?.payStatus == PayStatus.paid;

      if (isSettled) {
        settledCount++;
        collectedPaise += amountPaise;
      }

      final isTravel = session.category.isTravel;
      final payeeLabel = isTravel ? 'Provider' : 'Restaurant';
      final String statusTag;
      if (isHost) {
        statusTag = '[Host · Paid $payeeLabel]';
      } else if (s?.payStatus == PayStatus.paid) {
        statusTag = '[Paid ✓]';
      } else if (s?.payStatus == PayStatus.pending) {
        statusTag = s?.payPreference == PayPreference.payRestaurant
            ? '[Pending · Paid $payeeLabel]'
            : '[Pending Host Confirmation]';
      } else if (s?.payPreference == PayPreference.payLater) {
        statusTag = '[Pay Later]';
      } else {
        statusTag = '[Unpaid]';
      }

      buffer.writeln(
        '• ${p.displayName}: ${CurrencyFormatter.formatPaise(amountPaise)} $statusTag',
      );

      // Include each participant's claimed items using exact integer-paise split.
      for (final item in session.items) {
        final claimantIds = claims
            .where((c) => c.itemId == item.id)
            .map((c) => c.participantId)
            .toSet();
        if (!claimantIds.contains(p.id)) {
          continue;
        }
        final shares = splitExact(item.pricePaise, {
          for (final id in claimantIds) id: 1,
        });
        final sharePaise = shares[p.id] ?? 0;
        final splitNote = claimantIds.length > 1
            ? ' · split by ${claimantIds.length}'
            : '';
        buffer.writeln(
          '  - ${item.name} (${CurrencyFormatter.formatPaise(sharePaise)}$splitNote)',
        );
      }
    }

    buffer
      ..writeln()
      ..writeln(
        '📊 *Progress:* $settledCount of ${participants.length} settled (${CurrencyFormatter.formatPaise(collectedPaise)} / ${CurrencyFormatter.formatPaise(session.totalPaise)})',
      )
      ..writeln('Coordinated with Spliqo (https://spliqo.devakesu.com)');

    return buffer.toString();
  }

  Future<void> _shareViaApp(BuildContext context) async {
    unawaited(HapticFeedbackService.impact());
    final text = _generateSummaryText();
    await SharePlus.instance.share(
      ShareParams(text: text, subject: 'Settlement for ${session.title}'),
    );
  }

  void _copyToClipboard(BuildContext context) {
    unawaited(HapticFeedbackService.lightImpact());
    final text = _generateSummaryText();
    unawaited(Clipboard.setData(ClipboardData(text: text)));
    _copiedResetTimer?.cancel();
    setState(() => _copied = true);
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copied = false);
      }
    });
    SpliqoToast.success(context, 'Settlement breakdown copied to clipboard');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final summaryText = _generateSummaryText();
    final sheetHeight = MediaQuery.sizeOf(context).height * 0.75;

    return SizedBox(
      height: sheetHeight,
      child: Material(
        color: colors.surface,
        borderRadius: const BorderRadius.vertical(
          top: Radius.circular(AppRadius.lg),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md + 4,
              vertical: AppSpacing.md,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Grab handle
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: AppSpacing.sm + 4),
                    decoration: BoxDecoration(
                      color: colors.dragHandle,
                      borderRadius: AppRadius.roundedFull,
                    ),
                  ),
                ),
                Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primarySoftBg,
                        borderRadius: AppRadius.roundedSm,
                        border: Border.all(color: colors.primaryBorder),
                      ),
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: Icon(
                          Icons.receipt_long_rounded,
                          color: colors.primaryFg,
                          size: 20,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 4),
                    Expanded(
                      child: Text(
                        'Share Settlement Breakdown',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: Icon(
                        Icons.close_rounded,
                        color: colors.textSecondary,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm + 4),

                // Expanded scrollable preview card filling the 3/4-height sheet
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 14, 6, 14),
                    decoration: BoxDecoration(
                      color: colors.surfaceVariant,
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(color: colors.border),
                    ),
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: (notification) {
                        final maxExtent = notification.metrics.maxScrollExtent;
                        if ((maxExtent > 1.0) != _isScrollable) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            _updateScrollable(notification.metrics);
                          });
                        }
                        return false;
                      },
                      child: RawScrollbar(
                        controller: _scrollController,
                        thumbVisibility: _isScrollable,
                        thickness: 4,
                        radius: const Radius.circular(AppRadius.full),
                        minThumbLength: 36,
                        thumbColor: colors.borderStrong.withValues(alpha: 0.7),
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          padding: EdgeInsets.only(
                            right: _isScrollable ? 12 : 8,
                          ),
                          child: SelectableText(
                            summaryText,
                            style: TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 12,
                              height: 1.45,
                              color: colors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.md),

                // Share & Copy Action Buttons
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copyToClipboard(context),
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedLg,
                          ),
                        ),
                        icon: AnimatedSwitcher(
                          duration: disableAnimations
                              ? Duration.zero
                              : const Duration(milliseconds: 180),
                          transitionBuilder: (child, anim) => ScaleTransition(
                            scale: anim,
                            child: FadeTransition(opacity: anim, child: child),
                          ),
                          child: Icon(
                            _copied ? Icons.check_rounded : Icons.copy_rounded,
                            key: ValueKey(_copied),
                            size: 16,
                          ),
                        ),
                        label: const Text('Copy Text'),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Expanded(
                      flex: 2,
                      child: ElevatedButton.icon(
                        onPressed: () => _shareViaApp(context),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                          backgroundColor: AppColors.brandPrimary,
                          foregroundColor: AppColors.white,
                          shape: const RoundedRectangleBorder(
                            borderRadius: AppRadius.roundedLg,
                          ),
                        ),
                        icon: const Icon(Icons.share_rounded, size: 18),
                        label: const Text('Share to WhatsApp / Apps'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
