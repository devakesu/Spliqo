import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_dialog.dart';

/// Drop-in amount/cost/charges input field that opens Spliqo's calculator popup
/// instead of the system keyboard.
///
/// Preserves [FormField] validation, [TextEditingController] compatibility,
/// and tabular numerals while preventing direct OS keyboard invocation.
class AmountCalculatorField extends StatelessWidget {
  const new({
    required this.controller,
    required this.calculatorTitle,
    this.fieldKey,
    this.focusNode,
    this.decoration = const InputDecoration(),
    this.validator,
    this.onChanged,
    this.onSubmitted,
    this.calculatorIcon,
    this.calculatorIconColor,
    this.maxPaise = maxReceiptTotalPaise,
    this.allowZero = true,
    this.allowEmpty = true,
    this.enabled = true,
    this.style,
    super.key,
  });

  /// Key applied to the inner [TextFormField] (keeps existing finder keys intact).
  final Key? fieldKey;
  final TextEditingController controller;
  final FocusNode? focusNode;
  final InputDecoration decoration;
  final FormFieldValidator<String>? validator;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onSubmitted;
  final String calculatorTitle;
  final IconData? calculatorIcon;
  final Color? calculatorIconColor;
  final int maxPaise;
  final bool allowZero;
  final bool allowEmpty;
  final bool enabled;
  final TextStyle? style;

  Future<void> _openCalculator(BuildContext context) async {
    if (!enabled) {
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(HapticFeedbackService.selection());

    final result = await showAmountCalculatorPopup(
      context: context,
      title: calculatorTitle,
      initialText: controller.text,
      icon: calculatorIcon,
      iconColor: calculatorIconColor,
      maxPaise: maxPaise,
      allowZero: allowZero,
      allowEmpty: allowEmpty,
    );

    if (result == null) {
      return;
    }

    if (result.cleared) {
      controller.clear();
      onChanged?.call('');
      onSubmitted?.call();
      return;
    }

    final paise = result.paise;
    if (paise == null) {
      return;
    }

    final formatted = PaiseParser.formatEditablePaise(paise);
    controller.value = TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: formatted.length),
    );
    onChanged?.call(formatted);
    onSubmitted?.call();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final effectiveStyle = (style ?? const TextStyle()).copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    final effectiveDecoration = decoration.suffixIcon == null
        ? decoration.copyWith(
            suffixIcon: ExcludeSemantics(
              child: Icon(
                Icons.calculate_outlined,
                size: 18,
                color: enabled
                    ? colors.textMuted
                    : colors.textMuted.withValues(alpha: 0.45),
              ),
            ),
            suffixIconConstraints: const BoxConstraints(
              minWidth: 34,
              minHeight: 34,
            ),
          )
        : decoration;

    return TextFormField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      readOnly: true,
      showCursor: false,
      enableInteractiveSelection: false,
      keyboardType: TextInputType.none,
      style: effectiveStyle,
      decoration: effectiveDecoration,
      validator: validator,
      onTap: () => unawaited(_openCalculator(context)),
    );
  }
}
