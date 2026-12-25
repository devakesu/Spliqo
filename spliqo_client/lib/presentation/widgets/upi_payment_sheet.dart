import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';

enum UpiPaymentSheetMode { payToHost, payRestaurant }

/// Aesthetic UPI hand-off sheet supporting both Pay to Host and Pay Directly
/// to Restaurant (STANDARDS.md §11.2, §11.4, §11.5 & §11.7).
///
/// SECURITY:
/// - Launches UPI app home screens only (never P2P `upi://pay` deep links).
/// - On-device pinned notification shows large exact amount + reference code
///   only; raw UPI IDs and phone numbers are NEVER included in notification text.
class UpiPaymentSheet extends ConsumerStatefulWidget {
  const new({
    required this.sessionId,
    required this.mode,
    required this.amountPaise,
    required this.referenceCode,
    required this.payeeName,
    required this.onMarkPaid,
    this.intent,
    this.isTravel = false,
    this.isRide = false,
    super.key,
  });

  final String sessionId;
  final UpiPaymentSheetMode mode;
  final int amountPaise;
  final String referenceCode;
  final String payeeName;
  final PaymentIntentModel? intent;
  final Future<void> Function() onMarkPaid;
  final bool isTravel;
  final bool isRide;

  static Future<bool?> show(
    BuildContext context, {
    required String sessionId,
    required UpiPaymentSheetMode mode,
    required int amountPaise,
    required String referenceCode,
    required String payeeName,
    required Future<void> Function() onMarkPaid,
    PaymentIntentModel? intent,
    bool isTravel = false,
    bool isRide = false,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => UpiPaymentSheet(
        sessionId: sessionId,
        mode: mode,
        amountPaise: amountPaise,
        referenceCode: referenceCode,
        payeeName: payeeName,
        intent: intent,
        onMarkPaid: onMarkPaid,
        isTravel: isTravel,
        isRide: isRide,
      ),
    );
  }

  @override
  ConsumerState<UpiPaymentSheet> createState() => _UpiPaymentSheetState();
}

class _UpiPaymentSheetState extends ConsumerState<UpiPaymentSheet> {
  List<InstalledUpiApp> _upiApps = const <InstalledUpiApp>[];
  bool _loadingApps = true;
  bool _isSubmitting = false;
  String? _copiedKey;
  Timer? _copiedResetTimer;

  bool get _isPayToHost => widget.mode == UpiPaymentSheetMode.payToHost;

  @override
  void initState() {
    super.initState();
    unawaited(_loadInstalledApps());
  }

  @override
  void dispose() {
    _copiedResetTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadInstalledApps() async {
    final apps = await ref
        .read(paymentAssistServiceProvider)
        .getInstalledUpiApps();
    if (!mounted) {
      return;
    }
    setState(() {
      _upiApps = apps;
      _loadingApps = false;
    });
  }

  String get _formattedAmountRupees =>
      CurrencyFormatter.formatPaise(widget.amountPaise);

  String get _plainAmountForClipboard =>
      '${widget.amountPaise ~/ 100}.${(widget.amountPaise % 100).toString().padLeft(2, '0')}';

  void _setCopiedIndicator(String key) {
    _copiedResetTimer?.cancel();
    setState(() => _copiedKey = key);
    _copiedResetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) {
        setState(() => _copiedKey = null);
      }
    });
  }

  void _showToast(
    String message, {
    SpliqoToastType type = SpliqoToastType.info,
  }) {
    if (!mounted) {
      return;
    }
    SpliqoToast.show(context, message: message, type: type);
  }

  Future<void> _postPinnedNotification({required String subtitle}) async {
    // SECURITY: headerLabel, formattedAmount, and subtitle NEVER include raw
    // UPI IDs or phone numbers (STANDARDS.md §11.7).
    final headerLabel = buildPaymentNotificationHeader(
      isPayToHost: _isPayToHost,
      payeeName: widget.payeeName,
      referenceCode: widget.referenceCode,
      isTravel: widget.isTravel,
    );

    await ref
        .read(paymentAssistServiceProvider)
        .showPaymentNotification(
          sessionId: widget.sessionId,
          headerLabel: headerLabel,
          formattedAmount: _formattedAmountRupees,
          subtitle: subtitle,
        );
  }

  Future<void> _copyAmount() async {
    unawaited(HapticFeedbackService.lightImpact());
    unawaited(Clipboard.setData(ClipboardData(text: _plainAmountForClipboard)));
    _setCopiedIndicator('amount');
    await _postPinnedNotification(
      subtitle: _isPayToHost
          ? 'Amount copied — open your UPI app to pay ${widget.payeeName}'
          : (widget.isRide
                ? 'Amount copied — enter exact amount for ride provider'
                : (widget.isTravel
                      ? 'Amount copied — enter exact amount for transit provider'
                      : 'Amount copied — enter exact amount in your UPI app at restaurant')),
    );
    _showToast(
      'Amount copied · pinned reminder active',
      type: SpliqoToastType.success,
    );
  }

  Future<void> _copyUpiId(String vpa) async {
    unawaited(HapticFeedbackService.lightImpact());
    unawaited(Clipboard.setData(ClipboardData(text: vpa)));
    _setCopiedIndicator('upi_0');
    await _postPinnedNotification(
      subtitle: 'UPI ID copied — paste in your UPI app & enter exact amount',
    );
    _showToast(
      'UPI ID copied · pinned amount alert active',
      type: SpliqoToastType.success,
    );
  }

  Future<void> _copyPhone(String phone) async {
    unawaited(HapticFeedbackService.lightImpact());
    unawaited(Clipboard.setData(ClipboardData(text: phone)));
    _setCopiedIndicator('phone');
    await _postPinnedNotification(
      subtitle:
          'UPI number copied — paste in your UPI app & enter exact amount',
    );
    _showToast(
      'UPI number copied · pinned amount alert active',
      type: SpliqoToastType.success,
    );
  }

  Future<void> _onTapUpiApp(InstalledUpiApp app) async {
    unawaited(HapticFeedbackService.impact());

    final String subtitle;
    if (_isPayToHost) {
      final intent = widget.intent;
      if (intent != null && intent.hasHostPayoutDetails) {
        final isPhone = intent.payoutMethodType == PayoutMethodType.upiPhone;
        unawaited(
          Clipboard.setData(ClipboardData(text: intent.payoutMethodValue!)),
        );
        subtitle = isPhone
            ? 'UPI number copied — paste in ${app.name} & enter exact amount'
            : 'UPI ID copied — paste in ${app.name} & enter exact amount';
      } else {
        unawaited(
          Clipboard.setData(ClipboardData(text: _plainAmountForClipboard)),
        );
        subtitle = 'Enter exact amount in ${app.name} for ${widget.payeeName}';
      }
    } else {
      unawaited(
        Clipboard.setData(ClipboardData(text: _plainAmountForClipboard)),
      );
      subtitle = widget.isRide
          ? 'Enter exact amount in ${app.name} for ride provider'
          : (widget.isTravel
                ? 'Enter exact amount in ${app.name} for transit provider'
                : 'Enter exact amount in ${app.name} at restaurant');
    }

    await _postPinnedNotification(subtitle: subtitle);
    final launched = await ref
        .read(paymentAssistServiceProvider)
        .launchUpiApp(app.id);
    if (!launched && mounted) {
      _showToast('Copied! Open ${app.name} manually to complete payment.');
    }
  }

  Future<void> _confirmAndMarkPaid() async {
    if (_isSubmitting) {
      return;
    }
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final title = _isPayToHost
        ? 'Notify host you paid?'
        : (widget.isTravel
              ? 'Confirm provider payment?'
              : 'Confirm restaurant payment?');
    final message = _isPayToHost
        ? 'Spliqo does not verify bank transfers. They will confirm once it arrives in their account.'
        : (widget.isTravel
              ? 'Spliqo does not verify bank transfers. They will confirm once they verify your provider payment.'
              : 'Spliqo does not verify bank transfers. They will confirm once they verify your restaurant payment.');

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedXl,
          side: BorderSide(color: colors.border),
        ),
        titlePadding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.lg,
          AppSpacing.sm + 2,
        ),
        contentPadding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.md + 4,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(
          AppSpacing.lg,
          0,
          AppSpacing.lg,
          AppSpacing.lg,
        ),
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: colors.primarySoftBg,
                borderRadius: AppRadius.roundedSm,
                border: Border.all(color: colors.primaryBorder),
              ),
              child: Icon(
                Icons.notifications_active_rounded,
                color: colors.primaryFg,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpacing.sm + 4),
            Expanded(
              child: Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.md,
                vertical: AppSpacing.sm + 6,
              ),
              decoration: BoxDecoration(
                color: colors.primarySoftBg,
                borderRadius: AppRadius.roundedLg,
                border: Border.all(color: colors.primaryBorder),
              ),
              child: Column(
                children: [
                  Text(
                    _formattedAmountRupees,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w900,
                      color: colors.primaryFg,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text.rich(
                    TextSpan(
                      text: _isPayToHost ? 'to ' : 'Notify ',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: colors.textSecondary,
                      ),
                      children: [
                        TextSpan(
                          text: widget.payeeName,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: colors.textPrimary,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.sm + 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textSecondary,
                height: 1.4,
              ),
            ),
          ],
        ),
        actions: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ElevatedButton.icon(
                onPressed: () => Navigator.of(ctx).pop(true),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                  backgroundColor: AppColors.brandPrimary,
                  foregroundColor: AppColors.white,
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.roundedLg,
                  ),
                ),
                icon: const Icon(Icons.notifications_active_rounded, size: 18),
                label: const Text(
                  'Notify Host',
                  maxLines: 1,
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(height: AppSpacing.xs + 4),
              OutlinedButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(46),
                  foregroundColor: colors.textPrimary,
                  side: BorderSide(color: colors.borderStrong),
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.roundedLg,
                  ),
                ),
                child: const Text(
                  'Not Yet',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _isSubmitting = true);
    try {
      await widget.onMarkPaid();
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _isSubmitting = false);
        _showToast('Could not notify host: $e', type: SpliqoToastType.error);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final intent = widget.intent;
    final accentColor = _isPayToHost ? colors.primaryFg : colors.infoFg;
    final accentSoftBg = _isPayToHost
        ? colors.primarySoftBg
        : colors.infoSoftBg;
    final accentBorder = _isPayToHost
        ? colors.primaryBorder
        : colors.infoBorder;

    return PopScope(
      canPop: !_isSubmitting,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
          border: Border(top: BorderSide(color: colors.border)),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.90,
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.md + 4,
                AppSpacing.sm + 4,
                AppSpacing.md + 4,
                AppSpacing.md,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Grab handle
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

                  // Header
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: accentSoftBg,
                          borderRadius: AppRadius.roundedMd,
                          border: Border.all(color: accentBorder),
                        ),
                        child: Icon(
                          _isPayToHost
                              ? Icons.account_balance_wallet_rounded
                              : (widget.isRide
                                    ? Icons.local_taxi_rounded
                                    : (widget.isTravel
                                          ? Icons.directions_transit_rounded
                                          : Icons.restaurant_rounded)),
                          color: accentColor,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm + 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _isPayToHost
                                  ? 'Pay to ${widget.payeeName}'
                                  : (widget.isTravel
                                        ? 'Pay Provider Directly'
                                        : 'Pay Restaurant Directly'),
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.textPrimary,
                              ),
                            ),
                            Text(
                              _isPayToHost
                                  ? 'Copy UPI details & open any UPI app'
                                  : (widget.isRide
                                        ? 'Pay exact share directly to the ride provider via UPI'
                                        : (widget.isTravel
                                              ? 'Pay exact share directly to the transit provider via UPI'
                                              : 'Pay exact share at the counter via UPI')),
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: _isSubmitting
                            ? null
                            : () => Navigator.of(context).pop(false),
                        tooltip: 'Close',
                        icon: Icon(
                          Icons.close_rounded,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),

                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Final Amount Hero Strip
                          Container(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            decoration: BoxDecoration(
                              color: accentSoftBg,
                              borderRadius: AppRadius.roundedLg,
                              border: Border.all(color: accentBorder),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: AppSpacing.xs + 2,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colors.surface,
                                              borderRadius:
                                                  AppRadius.roundedFull,
                                              border: Border.all(
                                                color: accentBorder,
                                              ),
                                            ),
                                            child: Text(
                                              'FINAL',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w800,
                                                color: accentColor,
                                                letterSpacing: 0.4,
                                              ),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: colors.surface,
                                              borderRadius:
                                                  AppRadius.roundedFull,
                                              border: Border.all(
                                                color: colors.border,
                                              ),
                                            ),
                                            child: Text(
                                              'REF ${widget.referenceCode}',
                                              style: TextStyle(
                                                fontSize: 10,
                                                fontWeight: FontWeight.w700,
                                                color: colors.textSecondary,
                                                letterSpacing: 0.3,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        _formattedAmountRupees,
                                        style: theme.textTheme.headlineMedium
                                            ?.copyWith(
                                              fontWeight: FontWeight.w900,
                                              color: colors.textPrimary,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                FilledButton.tonalIcon(
                                  onPressed: _copyAmount,
                                  style: FilledButton.styleFrom(
                                    minimumSize: const Size(48, 44),
                                    backgroundColor: colors.surface,
                                    foregroundColor: accentColor,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: AppRadius.roundedMd,
                                      side: BorderSide(color: accentBorder),
                                    ),
                                  ),
                                  icon: AnimatedSwitcher(
                                    duration: disableAnimations
                                        ? Duration.zero
                                        : const Duration(milliseconds: 180),
                                    transitionBuilder: (child, anim) =>
                                        ScaleTransition(
                                          scale: anim,
                                          child: FadeTransition(
                                            opacity: anim,
                                            child: child,
                                          ),
                                        ),
                                    child: Icon(
                                      _copiedKey == 'amount'
                                          ? Icons.check_rounded
                                          : Icons.copy_rounded,
                                      key: ValueKey(_copiedKey == 'amount'),
                                      size: 16,
                                    ),
                                  ),
                                  label: Text(
                                    _copiedKey == 'amount'
                                        ? 'Copied'
                                        : 'Copy Amount',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),

                          // Host Payout Details (payToHost only)
                          if (_isPayToHost) ...[
                            if (intent == null ||
                                !intent.hasHostPayoutDetails) ...[
                              Container(
                                padding: const EdgeInsets.all(AppSpacing.md),
                                decoration: BoxDecoration(
                                  color: colors.warningSoftBg,
                                  borderRadius: AppRadius.roundedLg,
                                  border: Border.all(
                                    color: colors.warningBorder,
                                  ),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Icon(
                                      Icons.info_outline_rounded,
                                      color: colors.warningFg,
                                      size: 20,
                                    ),
                                    const SizedBox(width: AppSpacing.sm + 2),
                                    Expanded(
                                      child: Text(
                                        "${widget.payeeName} hasn't added a UPI ID or mobile number in Profile yet. Ask them to add it or pay them offline.",
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: colors.textPrimary,
                                              height: 1.4,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: AppSpacing.md),
                            ] else ...[
                              if (intent.payoutMethodType ==
                                  PayoutMethodType.upiId) ...[
                                Text(
                                  'HOST UPI ID',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: colors.textSecondary,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs + 2),
                                _CopyIdentifierCard(
                                  icon: Icons.alternate_email_rounded,
                                  value: intent.payoutMethodValue!,
                                  isSelected: true,
                                  isCopied: _copiedKey == 'upi_0',
                                  copyLabel: 'Copy UPI ID',
                                  onTap: () =>
                                      _copyUpiId(intent.payoutMethodValue!),
                                ),
                                const SizedBox(height: AppSpacing.md),
                              ] else if (intent.payoutMethodType ==
                                  PayoutMethodType.upiPhone) ...[
                                Text(
                                  'HOST UPI MOBILE NUMBER',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: colors.textSecondary,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                                const SizedBox(height: AppSpacing.xs + 2),
                                _CopyIdentifierCard(
                                  icon: Icons.phone_android_rounded,
                                  value: intent.payoutMethodValue!,
                                  isSelected: true,
                                  isCopied: _copiedKey == 'phone',
                                  copyLabel: 'Copy Number',
                                  onTap: () =>
                                      _copyPhone(intent.payoutMethodValue!),
                                ),
                                const SizedBox(height: AppSpacing.md),
                              ],
                            ],
                          ],

                          // Installed UPI Apps Picker
                          Row(
                            children: [
                              Icon(
                                Icons.apps_rounded,
                                size: 16,
                                color: colors.textSecondary,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  'OPEN IN UPI APP',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: colors.textSecondary,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: AppSpacing.xs + 4),
                          if (_loadingApps)
                            const Padding(
                              padding: EdgeInsets.symmetric(
                                vertical: AppSpacing.md,
                              ),
                              child: Center(
                                child: SpliqoProgressIndicator.compact(
                                  size: 24,
                                ),
                              ),
                            )
                          else if (_upiApps.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(AppSpacing.sm + 4),
                              decoration: BoxDecoration(
                                color: colors.surfaceVariant,
                                borderRadius: AppRadius.roundedMd,
                                border: Border.all(color: colors.border),
                              ),
                              child: Text(
                                'Open your preferred UPI app manually after copying above — the pinned amount alert will guide you.',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: colors.textSecondary,
                                  height: 1.4,
                                ),
                              ),
                            )
                          else
                            Wrap(
                              spacing: AppSpacing.sm,
                              runSpacing: AppSpacing.sm,
                              children: _upiApps
                                  .map(
                                    (app) => _UpiAppTile(
                                      app: app,
                                      onTap: () => _onTapUpiApp(app),
                                    ),
                                  )
                                  .toList(),
                            ),
                          const SizedBox(height: AppSpacing.md),

                          // Pinned notification hint
                          Container(
                            padding: const EdgeInsets.all(AppSpacing.sm + 4),
                            decoration: BoxDecoration(
                              color: colors.surfaceVariant,
                              borderRadius: AppRadius.roundedMd,
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.notifications_active_rounded,
                                  size: 16,
                                  color: colors.textSecondary,
                                ),
                                const SizedBox(width: AppSpacing.sm),
                                Expanded(
                                  child: Text(
                                    'A pinned amount reminder stays visible while you pay and clears automatically once ${widget.payeeName} confirms.',
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      color: colors.textSecondary,
                                      fontSize: 11.5,
                                      height: 1.35,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: AppSpacing.md),
                        ],
                      ),
                    ),
                  ),

                  // Bottom Primary Confirmation Button
                  ElevatedButton.icon(
                    onPressed: _isSubmitting ? null : _confirmAndMarkPaid,
                    style: ElevatedButton.styleFrom(
                      minimumSize: const Size.fromHeight(50),
                      backgroundColor: _isPayToHost
                          ? AppColors.brandPrimary
                          : colors.infoFg,
                      foregroundColor: AppColors.white,
                      shape: const RoundedRectangleBorder(
                        borderRadius: AppRadius.roundedLg,
                      ),
                    ),
                    icon: _isSubmitting
                        ? const SpliqoProgressIndicator.compact(
                            size: 18,
                            color: AppColors.white,
                          )
                        : const Icon(Icons.check_circle_outline_rounded),
                    label: Text(
                      _isPayToHost
                          ? "I've Paid Host · Notify Host"
                          : (widget.isTravel
                                ? "I've Paid the Provider · Notify Host"
                                : "I've Paid the Restaurant · Notify Host"),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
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

class _CopyIdentifierCard extends StatelessWidget {
  const new({
    required this.icon,
    required this.value,
    required this.isSelected,
    required this.isCopied,
    required this.copyLabel,
    required this.onTap,
  });

  final IconData icon;
  final String value;
  final bool isSelected;
  final bool isCopied;
  final String copyLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Material(
      color: isSelected ? colors.primarySoftBg : colors.surfaceVariant,
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedMd,
        side: BorderSide(
          color: isSelected ? colors.primaryBorder : colors.border,
          width: isSelected ? 1.3 : 1,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: AppRadius.roundedMd,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 54),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.sm + 4,
              vertical: AppSpacing.sm,
            ),
            child: Row(
              children: [
                Icon(
                  icon,
                  size: 18,
                  color: isSelected ? colors.primaryFg : colors.textSecondary,
                ),
                const SizedBox(width: AppSpacing.sm + 2),
                Expanded(
                  child: SelectableText(
                    value,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                TextButton.icon(
                  onPressed: onTap,
                  style: TextButton.styleFrom(
                    foregroundColor: colors.primaryFg,
                    minimumSize: const Size(48, 36),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm + 2,
                    ),
                  ),
                  icon: Icon(
                    isCopied ? Icons.check_rounded : Icons.copy_rounded,
                    size: 15,
                  ),
                  label: Text(
                    isCopied ? 'Copied' : copyLabel,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UpiAppTile extends StatelessWidget {
  const new({required this.app, required this.onTap});

  final InstalledUpiApp app;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final hasBytes = app.iconBytes != null && app.iconBytes!.isNotEmpty;

    return Semantics(
      button: true,
      label: 'Open ${app.name}',
      child: Material(
        color: colors.surfaceVariant,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.roundedMd,
          side: BorderSide(color: colors.border),
        ),
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedMd,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 78, minHeight: 74),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.sm + 2,
                vertical: AppSpacing.sm,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasBytes)
                    ClipRRect(
                      borderRadius: AppRadius.roundedSm,
                      child: Image.memory(
                        app.iconBytes!,
                        width: 34,
                        height: 34,
                        fit: BoxFit.cover,
                      ),
                    )
                  else
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: colors.infoSoftBg,
                        borderRadius: AppRadius.roundedSm,
                        border: Border.all(color: colors.infoBorder),
                      ),
                      child: Center(
                        child: Text(
                          app.name.substring(0, 1).toUpperCase(),
                          style: TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                            color: colors.infoFg,
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    app.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                      color: colors.textPrimary,
                    ),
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
