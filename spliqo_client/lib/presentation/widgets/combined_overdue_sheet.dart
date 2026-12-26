import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';
import 'package:spliqo/presentation/widgets/subscription_ui_kit.dart';
import 'package:spliqo/presentation/widgets/upi_payment_sheet.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:uuid/uuid.dart';

/// Bottom sheet bundling multiple unpaid overdue subscription cycles owed to
/// the same host into ONE UPI payment transfer.
class CombinedOverdueSheet extends ConsumerStatefulWidget {
  const new({required this.bundle, super.key});

  final OverdueHostBundle bundle;

  static Future<bool?> show(
    BuildContext context, {
    required OverdueHostBundle bundle,
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => CombinedOverdueSheet(bundle: bundle),
    );
  }

  @override
  ConsumerState<CombinedOverdueSheet> createState() =>
      _CombinedOverdueSheetState();
}

class _CombinedOverdueSheetState extends ConsumerState<CombinedOverdueSheet> {
  late final Set<String> _selectedIds;
  bool _isLoadingIntent = false;
  String? _errorMessage;

  List<OverdueCycleItem> get _unpaidItems => widget.bundle.unpaidCycles;

  @override
  void initState() {
    super.initState();
    _selectedIds = {for (final c in _unpaidItems) c.sessionId};
  }

  int get _selectedTotalPaise => _unpaidItems
      .where((c) => _selectedIds.contains(c.sessionId))
      .fold<int>(0, (sum, c) => sum + c.amountPaise);

  Future<void> _startCombinedPayment() async {
    if (_selectedIds.isEmpty || _isLoadingIntent) {
      return;
    }
    setState(() {
      _isLoadingIntent = true;
      _errorMessage = null;
    });
    final selectedList = _selectedIds.toList()..sort();
    try {
      final repo = ref.read(subscriptionRepositoryProvider);
      final intentModel = await repo.fetchCombinedPaymentIntent(
        sessionIds: selectedList,
      );
      if (!mounted) {
        return;
      }
      setState(() => _isLoadingIntent = false);

      final marked = await UpiPaymentSheet.show(
        context,
        sessionId: selectedList.first,
        mode: UpiPaymentSheetMode.payToHost,
        amountPaise: intentModel.totalAmountPaise,
        referenceCode: intentModel.referenceCode,
        payeeName: intentModel.payeeName,
        intent: intentModel.toPaymentIntent(),
        onMarkPaid: () async {
          await repo.markCombinedPaymentsPending(
            sessionIds: selectedList,
            idempotencyKey: const Uuid().v4(),
          );
        },
      );
      if (marked == true && mounted) {
        ref.invalidate(subscriptionsHubProvider);
        SpliqoToast.success(
          context,
          'Marked ${selectedList.length} cycles as sent · waiting for host confirmation.',
        );
        Navigator.of(context).pop(true);
      }
    } on Object {
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoadingIntent = false;
        _errorMessage =
            'Could not load payment details right now. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.82,
        ),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: const BorderRadius.vertical(
            top: Radius.circular(AppRadius.xl),
          ),
          border: Border.all(color: colors.border),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: AppSpacing.sm),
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
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.sm,
                AppSpacing.sm + 4,
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: colors.primarySoftBg,
                      borderRadius: AppRadius.roundedMd,
                      border: Border.all(color: colors.primaryBorder),
                    ),
                    child: Icon(
                      Icons.layers_rounded,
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
                          'Pay ${widget.bundle.hostDisplayName}',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Bundle multiple overdue cycles into one UPI transfer.',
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
            ),
            Divider(height: 1, color: colors.border),
            if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.lg,
                  AppSpacing.sm,
                  AppSpacing.lg,
                  0,
                ),
                child: Text(
                  _errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.errorFg,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                padding: const EdgeInsets.all(AppSpacing.md),
                itemCount: _unpaidItems.length,
                separatorBuilder: (_, _) =>
                    const SizedBox(height: AppSpacing.sm),
                itemBuilder: (_, index) {
                  final item = _unpaidItems[index];
                  final selected = _selectedIds.contains(item.sessionId);
                  final pal = subscriptionPaletteForKey(colors, item.iconKey);

                  return Semantics(
                    toggled: selected,
                    child: Material(
                      color: selected
                          ? colors.primarySoftBg
                          : colors.surfaceVariant,
                      borderRadius: AppRadius.roundedMd,
                      child: InkWell(
                        borderRadius: AppRadius.roundedMd,
                        onTap: () {
                          unawaited(HapticFeedbackService.selection());
                          setState(() {
                            if (selected) {
                              _selectedIds.remove(item.sessionId);
                            } else {
                              _selectedIds.add(item.sessionId);
                            }
                          });
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 60),
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.sm + 4,
                            vertical: AppSpacing.sm,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: AppRadius.roundedMd,
                            border: Border.all(
                              color: selected
                                  ? colors.primaryBorder
                                  : colors.border,
                              width: selected ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                selected
                                    ? Icons.check_box_rounded
                                    : Icons.check_box_outline_blank_rounded,
                                color: selected
                                    ? colors.primaryFg
                                    : colors.textMuted,
                              ),
                              const SizedBox(width: AppSpacing.sm),
                              Container(
                                width: 34,
                                height: 34,
                                decoration: BoxDecoration(
                                  color: pal.softBg,
                                  borderRadius: AppRadius.roundedSm,
                                  border: Border.all(color: pal.border),
                                ),
                                child: Icon(
                                  subscriptionIconForKey(item.iconKey),
                                  size: 18,
                                  color: pal.fg,
                                ),
                              ),
                              const SizedBox(width: AppSpacing.sm + 2),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.templateTitle,
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            color: colors.textPrimary,
                                          ),
                                    ),
                                    if (item.cycleKey != null)
                                      Text(
                                        'Cycle ${item.cycleKey}',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: colors.textSecondary,
                                            ),
                                      ),
                                  ],
                                ),
                              ),
                              Text(
                                CurrencyFormatter.formatPaise(item.amountPaise),
                                style: theme.textTheme.bodyMedium?.copyWith(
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
                      ),
                    ),
                  );
                },
              ),
            ),
            Divider(height: 1, color: colors.border),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.md,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: ElevatedButton.icon(
                onPressed: _selectedIds.isEmpty || _isLoadingIntent
                    ? null
                    : () => unawaited(_startCombinedPayment()),
                style: ElevatedButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                  backgroundColor: colors.actionPrimaryBg,
                  foregroundColor: AppColors.white,
                  disabledBackgroundColor: colors.actionDisabledBg,
                  disabledForegroundColor: colors.actionDisabledFg,
                  shape: const RoundedRectangleBorder(
                    borderRadius: AppRadius.roundedLg,
                  ),
                ),
                icon: _isLoadingIntent
                    ? const SpliqoProgressIndicator.compact(
                        size: 18,
                        color: AppColors.white,
                      )
                    : const Icon(Icons.payments_rounded, size: 19),
                label: Text(
                  _selectedIds.isEmpty
                      ? 'Select cycles to pay'
                      : 'Pay ${CurrencyFormatter.formatPaise(_selectedTotalPaise)} (${_selectedIds.length} ${_selectedIds.length == 1 ? 'cycle' : 'cycles'})',
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
