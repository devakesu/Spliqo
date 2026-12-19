import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';

/// Tactile, compact line-item editor card for the Food Bill form.
///
/// Layout:
/// - Row 1: index badge + editable item name + delete button
/// - Row 2: expanded unit price (₹) + compact animated quantity stepper
/// - Footer strip: subtle breakdown (`2 × ₹269.00`) + right-aligned tabular line total
class FoodBillItemCard extends StatelessWidget {
  const new({
    required this.index,
    required this.item,
    required this.nameController,
    required this.priceController,
    required this.canDelete,
    required this.canIncrementQty,
    required this.onNameChanged,
    required this.onPriceChanged,
    required this.onQuantityChanged,
    required this.onDelete,
    this.nameFocusNode,
    this.priceFocusNode,
    this.onNameSubmitted,
    this.onPriceSubmitted,
    super.key,
  });

  final int index;
  final FoodDraftLineItem item;
  final TextEditingController nameController;
  final TextEditingController priceController;
  final bool canDelete;
  final bool canIncrementQty;
  final ValueChanged<String> onNameChanged;
  final ValueChanged<String> onPriceChanged;
  final ValueChanged<int> onQuantityChanged;
  final VoidCallback onDelete;
  final FocusNode? nameFocusNode;
  final FocusNode? priceFocusNode;
  final VoidCallback? onNameSubmitted;
  final VoidCallback? onPriceSubmitted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: ClipRRect(
        borderRadius: AppRadius.roundedLg,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Editable inputs area
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.sm + 6,
                AppSpacing.sm + 6,
                AppSpacing.xs + 4,
                AppSpacing.sm + 4,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Row 1: index badge + Item name + Remove button
                  Row(
                    children: [
                      Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: colors.secondarySoftBg,
                          borderRadius: AppRadius.roundedSm,
                        ),
                        child: Text(
                          '${index + 1}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colors.secondaryFg,
                            fontWeight: FontWeight.w800,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm + 2),
                      Expanded(
                        child: TextFormField(
                          key: ValueKey('dish_name_${item.localId}'),
                          controller: nameController,
                          focusNode: nameFocusNode,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                          maxLength: maxItemNameLength,
                          onChanged: onNameChanged,
                          onFieldSubmitted: (_) => onNameSubmitted?.call(),
                          decoration: const InputDecoration(
                            labelText: AppStrings.foodBillDishNameLabel,
                            hintText: AppStrings.foodBillDishNameHint,
                            counterText: '',
                            isDense: true,
                            contentPadding: EdgeInsets.symmetric(
                              horizontal: AppSpacing.sm + 4,
                              vertical: AppSpacing.sm + 4,
                            ),
                          ),
                          validator: (value) {
                            if (value == null || value.trim().isEmpty) {
                              return AppStrings.foodBillDishNameRequired;
                            }
                            return null;
                          },
                        ),
                      ),
                      const SizedBox(width: AppSpacing.xxs),
                      IconButton(
                        key: ValueKey('dish_delete_${item.localId}'),
                        tooltip: AppStrings.foodBillRemoveDishTooltip,
                        onPressed: canDelete ? onDelete : null,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(44, 44),
                          foregroundColor: canDelete
                              ? colors.errorFg
                              : colors.textMuted.withValues(alpha: 0.4),
                        ),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm + 4),

                  // Row 2: Unit price (expanded) + Quantity stepper aligned beside it
                  Padding(
                    padding: const EdgeInsets.only(right: AppSpacing.xs + 2),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(width: 28 + AppSpacing.sm + 2),
                        Expanded(
                          child: TextFormField(
                            key: ValueKey('dish_price_${item.localId}'),
                            controller: priceController,
                            focusNode: priceFocusNode,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            textInputAction: TextInputAction.done,
                            inputFormatters: [
                              FilteringTextInputFormatter.allow(
                                RegExp(r'^\d{0,6}\.?\d{0,2}$'),
                              ),
                            ],
                            onChanged: onPriceChanged,
                            onFieldSubmitted: (_) => onPriceSubmitted?.call(),
                            decoration: const InputDecoration(
                              labelText: AppStrings.foodBillUnitPriceLabel,
                              hintText: AppStrings.foodBillUnitPriceHint,
                              prefixText: '₹ ',
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: AppSpacing.sm + 4,
                                vertical: AppSpacing.sm + 4,
                              ),
                            ),
                            validator: (value) {
                              final parsed = PaiseParser.parseRupeesToPaise(
                                value ?? '',
                              );
                              if (parsed == null) {
                                return AppStrings.foodBillUnitPriceInvalid;
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: AppSpacing.sm + 2),
                        _QuantityStepper(
                          localId: item.localId,
                          quantity: item.quantity,
                          canDecrement: item.quantity > 1,
                          canIncrement:
                              canIncrementQty &&
                              item.quantity < maxLineItemQuantity,
                          colors: colors,
                          disableAnimations: disableAnimations,
                          onChanged: onQuantityChanged,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // Soft tinted line-total footer strip
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surfaceVariant.withValues(alpha: 0.5),
                border: Border(top: BorderSide(color: colors.border)),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm + 6,
                  vertical: AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 28 + AppSpacing.sm + 2),
                    Expanded(
                      child: Text(
                        item.quantity > 1
                            ? '${item.quantity} × ${CurrencyFormatter.formatPaise(item.unitPricePaise)}'
                            : 'Line total',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: colors.textMuted,
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    Text(
                      CurrencyFormatter.formatPaise(item.lineTotalPaise),
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colors.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuantityStepper extends StatelessWidget {
  const new({
    required this.localId,
    required this.quantity,
    required this.canDecrement,
    required this.canIncrement,
    required this.colors,
    required this.disableAnimations,
    required this.onChanged,
  });

  final String localId;
  final int quantity;
  final bool canDecrement;
  final bool canIncrement;
  final AppSemanticColors colors;
  final bool disableAnimations;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceVariant.withValues(alpha: 0.72),
        borderRadius: AppRadius.roundedMd,
        border: Border.all(color: colors.border),
      ),
      child: SizedBox(
        height: 44,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _StepperButton(
              buttonKey: ValueKey('qty_dec_$localId'),
              icon: Icons.remove_rounded,
              tooltip: AppStrings.foodBillDecreaseQtyTooltip,
              enabled: canDecrement,
              colors: colors,
              onTap: () {
                unawaited(HapticFeedbackService.selection());
                onChanged(quantity - 1);
              },
            ),
            SizedBox(
              width: 26,
              child: Center(
                child: AnimatedSwitcher(
                  duration: disableAnimations
                      ? Duration.zero
                      : const Duration(milliseconds: 150),
                  transitionBuilder: (child, animation) => ScaleTransition(
                    scale: CurvedAnimation(
                      parent: animation,
                      curve: Curves.easeOutBack,
                    ),
                    child: FadeTransition(opacity: animation, child: child),
                  ),
                  child: Text(
                    '$quantity',
                    key: ValueKey('qty_val_${localId}_$quantity'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ),
            _StepperButton(
              buttonKey: ValueKey('qty_inc_$localId'),
              icon: Icons.add_rounded,
              tooltip: AppStrings.foodBillIncreaseQtyTooltip,
              enabled: canIncrement,
              colors: colors,
              onTap: () {
                unawaited(HapticFeedbackService.selection());
                onChanged(quantity + 1);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _StepperButton extends StatelessWidget {
  const new({
    required this.buttonKey,
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.colors,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String tooltip;
  final bool enabled;
  final AppSemanticColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: buttonKey,
      tooltip: tooltip,
      onPressed: enabled ? onTap : null,
      style: IconButton.styleFrom(
        minimumSize: const Size(38, 44),
        maximumSize: const Size(44, 44),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        foregroundColor: enabled ? colors.primaryFg : colors.textMuted,
      ),
      icon: Icon(icon, size: 18),
    );
  }
}
