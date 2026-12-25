import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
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
          Row(
            children: [
              Expanded(
                child: _FeeModeButton(
                  label: AppStrings.travelFeeSmart,
                  icon: Icons.auto_awesome_rounded,
                  selected: feeMode == TravelFeeMode.smart,
                  activeBg: colors.actionInfoBg,
                  inactiveBg: colors.infoSoftBg,
                  inactiveBorder: colors.infoBorder,
                  inactiveFg: colors.infoFg,
                  onTap: () => onFeeModeChanged(TravelFeeMode.smart),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _FeeModeButton(
                  label: AppStrings.travelFeeEqual,
                  icon: Icons.balance_rounded,
                  selected: feeMode == TravelFeeMode.equal,
                  activeBg: colors.actionPrimaryBg,
                  inactiveBg: colors.primarySoftBg,
                  inactiveBorder: colors.primaryBorder,
                  inactiveFg: colors.primaryFg,
                  onTap: () => onFeeModeChanged(TravelFeeMode.equal),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: _FeeModeButton(
                  label: AppStrings.travelFeeProportional,
                  icon: Icons.percent_rounded,
                  selected: feeMode == TravelFeeMode.proportional,
                  activeBg: colors.actionSecondaryBg,
                  inactiveBg: colors.secondarySoftBg,
                  inactiveBorder: colors.secondaryBorder,
                  inactiveFg: colors.secondaryFg,
                  onTap: () => onFeeModeChanged(TravelFeeMode.proportional),
                ),
              ),
            ],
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
                  icon: Icons.confirmation_number_outlined,
                  iconColor: colors.infoFg,
                  onChanged: onAmountChanged,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: _FeeInput(
                  controller: pgChargesController,
                  label: 'PG Charges',
                  icon: Icons.credit_card_outlined,
                  iconColor: colors.secondaryFg,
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
                  icon: Icons.percent_rounded,
                  iconColor: colors.warningFg,
                  onChanged: onAmountChanged,
                ),
              ),
              const SizedBox(width: AppSpacing.sm + 2),
              Expanded(
                child: _FeeInput(
                  controller: discountController,
                  label: 'Discount (−)',
                  icon: Icons.discount_outlined,
                  iconColor: colors.successFg,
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

class _FeeModeButton extends StatelessWidget {
  const new({
    required this.label,
    required this.icon,
    required this.selected,
    required this.activeBg,
    required this.inactiveBg,
    required this.inactiveBorder,
    required this.inactiveFg,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final Color activeBg;
  final Color inactiveBg;
  final Color inactiveBorder;
  final Color inactiveFg;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fg = selected ? AppColors.white : inactiveFg;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: selected ? activeBg : inactiveBg,
        borderRadius: AppRadius.roundedMd,
        child: InkWell(
          onTap: onTap,
          borderRadius: AppRadius.roundedMd,
          child: Container(
            constraints: const BoxConstraints(minHeight: 54),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs + 2,
              vertical: AppSpacing.sm,
            ),
            decoration: BoxDecoration(
              borderRadius: AppRadius.roundedMd,
              border: Border.all(
                color: selected ? activeBg : inactiveBorder,
                width: selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: fg),
                const SizedBox(height: 3),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w700,
                      fontSize: 12,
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

class _FeeInput extends StatelessWidget {
  const new({
    required this.controller,
    required this.label,
    required this.icon,
    required this.iconColor,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final IconData icon;
  final Color iconColor;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}$')),
      ],
      onChanged: (_) => onChanged(),
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 18, color: iconColor),
        prefixIconConstraints: const BoxConstraints(
          minWidth: 38,
          minHeight: 38,
        ),
        prefixText: '₹ ',
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: AppRadius.roundedMd,
          borderSide: BorderSide(color: colors.border),
        ),
      ),
    );
  }
}
