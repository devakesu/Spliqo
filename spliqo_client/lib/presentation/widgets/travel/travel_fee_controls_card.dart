import 'package:flutter/material.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/domain/models/travel_ticket_models.dart';

/// Compact fees & adjustments card with **Smart | Equal | Proportional** toggle.
class TravelFeeControlsCard extends StatelessWidget {
  const new({
    required this.feeMode,
    required this.onFeeModeChanged,
    required this.flatFeesController,
    required this.pgChargesController,
    required this.gstController,
    required this.discountController,
    required this.onAmountChanged,
    super.key,
  });

  final TravelFeeMode feeMode;
  final ValueChanged<TravelFeeMode> onFeeModeChanged;
  final TextEditingController flatFeesController;
  final TextEditingController pgChargesController;
  final TextEditingController gstController;
  final TextEditingController discountController;
  final VoidCallback onAmountChanged;

  String get _hintForMode => switch (feeMode) {
    TravelFeeMode.smart => AppStrings.travelFeeSmartHint,
    TravelFeeMode.equal => AppStrings.travelFeeEqualHint,
    TravelFeeMode.proportional => AppStrings.travelFeeProportionalHint,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: AppRadius.roundedLg,
        border: Border.all(color: colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.receipt_long_rounded, color: colors.infoFg, size: 18),
              const SizedBox(width: AppSpacing.sm),
              Text(
                AppStrings.travelFeeModeTitle,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w800,
                  color: colors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          SegmentedButton<TravelFeeMode>(
            segments: const [
              ButtonSegment<TravelFeeMode>(
                value: TravelFeeMode.smart,
                label: Text(AppStrings.travelFeeSmart),
              ),
              ButtonSegment<TravelFeeMode>(
                value: TravelFeeMode.equal,
                label: Text(AppStrings.travelFeeEqual),
              ),
              ButtonSegment<TravelFeeMode>(
                value: TravelFeeMode.proportional,
                label: Text(AppStrings.travelFeeProportional),
              ),
            ],
            selected: {feeMode},
            showSelectedIcon: false,
            onSelectionChanged: (sel) => onFeeModeChanged(sel.first),
          ),
          const SizedBox(height: AppSpacing.xs + 2),
          Text(
            _hintForMode,
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: [
              Expanded(
                child: _FeeInput(
                  controller: flatFeesController,
                  label: 'Flat / Conv. Fee',
                  onChanged: onAmountChanged,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: _FeeInput(
                  controller: pgChargesController,
                  label: 'PG Charges',
                  onChanged: onAmountChanged,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm + 2),
          Row(
            children: [
              Expanded(
                child: _FeeInput(
                  controller: gstController,
                  label: 'GST / Tax',
                  onChanged: onAmountChanged,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: _FeeInput(
                  controller: discountController,
                  label: 'Discount (−)',
                  onChanged: onAmountChanged,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FeeInput extends StatelessWidget {
  const new({
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: label,
        prefixText: '₹',
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: AppRadius.roundedMd,
          borderSide: BorderSide(color: colors.border),
        ),
      ),
    );
  }
}
