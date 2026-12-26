import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/theme/app_typography.dart';
import 'package:spliqo/core/utils/amount_calculator_engine.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';
import 'package:spliqo/core/utils/haptic_feedback_service.dart';
import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';

/// Result returned by [showAmountCalculatorPopup] when the user confirms.
@immutable
class AmountCalculatorResult {
  const new({this.paise, this.cleared = false});

  /// Exact integer paise result when [cleared] is false.
  final int? paise;

  /// True when the user cleared an optional amount field.
  final bool cleared;
}

/// Opens Spliqo's aesthetic calculator popup for entering or computing INR
/// amounts using exact integer/rational arithmetic.
Future<AmountCalculatorResult?> showAmountCalculatorPopup({
  required BuildContext context,
  required String title,
  String initialText = '',
  IconData? icon,
  Color? iconColor,
  int maxPaise = maxReceiptTotalPaise,
  bool allowZero = true,
  bool allowEmpty = true,
}) {
  return showSpliqoDialog<AmountCalculatorResult>(
    context: context,
    builder: (_) => AmountCalculatorDialog(
      title: title,
      initialText: initialText,
      icon: icon,
      iconColor: iconColor,
      maxPaise: maxPaise,
      allowZero: allowZero,
      allowEmpty: allowEmpty,
    ),
  );
}

/// Tactile, accessible calculator dialog for entering currency amounts.
///
/// Features:
/// - Recessed ledger display with live horizontally scrollable expression and
///   exact `BigInt` rational preview formatted via [CurrencyFormatter].
/// - 4×5 keypad with `AC`, `⌫` (long-press clears all), `%`, `÷`, `×`, `−`,
///   `+`, `=`, `00`, `.`, and digits `0–9`.
/// - Full Light & Dark semantic token parity, WCAG AA contrast, >= 48×48dp
///   touch targets, `Semantics` labels, haptics, and reduce-motion support.
class AmountCalculatorDialog extends StatefulWidget {
  const new({
    required this.title,
    this.initialText = '',
    this.icon,
    this.iconColor,
    this.maxPaise = maxReceiptTotalPaise,
    this.allowZero = true,
    this.allowEmpty = true,
    super.key,
  });

  final String title;
  final String initialText;
  final IconData? icon;
  final Color? iconColor;
  final int maxPaise;
  final bool allowZero;
  final bool allowEmpty;

  @override
  State<AmountCalculatorDialog> createState() => _AmountCalculatorDialogState();
}

class _AmountCalculatorDialogState extends State<AmountCalculatorDialog> {
  late final AmountCalculatorEngine _engine;

  @override
  void initState() {
    super.initState();
    _engine = AmountCalculatorEngine(
      initialText: widget.initialText,
      maxPaise: widget.maxPaise,
    );
  }

  void _onDigit(String digit) {
    unawaited(HapticFeedbackService.lightImpact());
    setState(() => _engine.inputDigit(digit));
  }

  void _onDoubleZero() {
    unawaited(HapticFeedbackService.lightImpact());
    setState(() => _engine.inputDoubleZero());
  }

  void _onDecimal() {
    unawaited(HapticFeedbackService.lightImpact());
    setState(() => _engine.inputDecimal());
  }

  void _onOperator(CalculatorOperator op) {
    unawaited(HapticFeedbackService.selection());
    setState(() => _engine.inputOperator(op));
  }

  void _onPercent() {
    unawaited(HapticFeedbackService.selection());
    setState(() => _engine.inputPercent());
  }

  void _onBackspace() {
    unawaited(HapticFeedbackService.selection());
    setState(() => _engine.backspace());
  }

  void _onClearAll() {
    unawaited(HapticFeedbackService.selection());
    setState(() => _engine.clearAll());
  }

  void _onEquals() {
    unawaited(HapticFeedbackService.impact());
    setState(() {
      _engine.commitEquals();
    });
  }

  String? _resolveErrorMessage(CalculatorEvaluation eval) {
    final err = eval.error;
    if (err != null) {
      return switch (err) {
        CalculatorError.divisionByZero =>
          AppStrings.calculatorDivisionByZeroError,
        CalculatorError.negativeResult => AppStrings.calculatorNegativeError,
        CalculatorError.exceedsLimit =>
          'Amount exceeds ${CurrencyFormatter.formatPaise(widget.maxPaise)} limit',
        CalculatorError.invalidExpression =>
          AppStrings.calculatorInvalidExpressionError,
      };
    }
    if (!eval.isEmpty && !widget.allowZero && eval.paise == 0) {
      return AppStrings.calculatorZeroNotAllowedError;
    }
    return null;
  }

  void _onApply() {
    final eval = _engine.evaluate();
    if (eval.isEmpty) {
      if (!widget.allowEmpty) {
        return;
      }
      unawaited(HapticFeedbackService.impact());
      Navigator.of(context).pop(const AmountCalculatorResult(cleared: true));
      return;
    }
    final errorMsg = _resolveErrorMessage(eval);
    if (errorMsg != null || eval.paise == null) {
      return;
    }
    unawaited(HapticFeedbackService.impact());
    Navigator.of(context).pop(AmountCalculatorResult(paise: eval.paise));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final eval = _engine.evaluate();
    final errorMessage = _resolveErrorMessage(eval);
    final activeOp = _engine.trailingOperator;
    final expr = _engine.displayExpression;

    final canApply = eval.isEmpty
        ? widget.allowEmpty
        : (errorMessage == null && eval.paise != null);

    final isClearing = eval.isEmpty && widget.allowEmpty;
    final applyLabel = isClearing
        ? AppStrings.calculatorClearAmountCTA
        : (eval.paise != null && errorMessage == null)
        ? '${AppStrings.calculatorApplyCTA} ${CurrencyFormatter.formatPaise(eval.paise!)}'
        : AppStrings.calculatorApplyCTA;

    final resolvedIconFg = widget.iconColor ?? colors.primaryFg;
    final resolvedMedallionBg = _softBgForIcon(colors, resolvedIconFg);
    final resolvedMedallionBorder = _borderForIcon(colors, resolvedIconFg);

    final displayBg = isDark ? colors.inputFill : colors.surfaceVariant;
    final displayBorderColor = errorMessage != null
        ? colors.errorBorder
        : colors.border;

    final readoutText = eval.isEmpty
        ? CurrencyFormatter.formatPaise(0)
        : (eval.paise != null
              ? CurrencyFormatter.formatPaise(eval.paise!)
              : '—');
    final readoutColor = errorMessage != null
        ? colors.errorFg
        : eval.isEmpty
        ? colors.textMuted
        : eval.hasOperator
        ? colors.primaryFg
        : colors.textPrimary;

    return Dialog(
      key: const ValueKey('amount_calculator_dialog'),
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.md,
        vertical: AppSpacing.md,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: AppRadius.roundedXl,
        side: BorderSide(color: colors.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SafeArea(
          top: false,
          bottom: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm + 4,
              AppSpacing.md,
              AppSpacing.md,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header row: semantic medallion + field title + close button
                Row(
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: resolvedMedallionBg,
                        borderRadius: AppRadius.roundedSm,
                        border: Border.all(color: resolvedMedallionBorder),
                      ),
                      child: SizedBox(
                        width: 36,
                        height: 36,
                        child: Icon(
                          widget.icon ?? Icons.calculate_rounded,
                          color: resolvedIconFg,
                          size: 19,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm + 2),
                    Expanded(
                      child: Text(
                        widget.title,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      key: const ValueKey('calc_close_btn'),
                      tooltip: AppStrings.calculatorCloseTooltip,
                      onPressed: () => Navigator.of(context).pop(),
                      style: IconButton.styleFrom(
                        minimumSize: const Size(48, 48),
                        foregroundColor: colors.textSecondary,
                      ),
                      icon: const Icon(Icons.close_rounded, size: 22),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.sm),

                // Recessed ledger display well
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: displayBg,
                    borderRadius: AppRadius.roundedLg,
                    border: Border.all(color: displayBorderColor, width: 1.2),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.md,
                      vertical: AppSpacing.sm + 4,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            reverse: true,
                            child: Text(
                              expr.isEmpty
                                  ? AppStrings.calculatorExpressionHint
                                  : expr,
                              key: const ValueKey('calc_expression_text'),
                              maxLines: 1,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: expr.isEmpty
                                    ? colors.textMuted
                                    : colors.textSecondary,
                                fontWeight: FontWeight.w600,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpacing.xs + 2),
                        Semantics(
                          liveRegion: true,
                          label: errorMessage != null
                              ? 'Error: $errorMessage'
                              : 'Amount $readoutText',
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.baseline,
                              textBaseline: TextBaseline.alphabetic,
                              children: [
                                if (eval.hasOperator &&
                                    eval.paise != null &&
                                    errorMessage == null) ...[
                                  Text(
                                    '= ',
                                    style: AppTypography.titleLarge.copyWith(
                                      color: colors.textMuted,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                                Text(
                                  readoutText,
                                  key: const ValueKey('calc_result_text'),
                                  style: AppTypography.displayMedium.copyWith(
                                    fontSize: 30,
                                    fontWeight: FontWeight.w800,
                                    color: readoutColor,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                // Conditional inline error pill (icon + text, never color alone)
                if (errorMessage != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      color: colors.errorSoftBg,
                      borderRadius: AppRadius.roundedSm,
                      border: Border.all(color: colors.errorBorder),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.sm + 2,
                        vertical: AppSpacing.xs + 2,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.error_outline_rounded,
                            size: 16,
                            color: colors.errorFg,
                          ),
                          const SizedBox(width: AppSpacing.xs + 2),
                          Expanded(
                            child: Text(
                              errorMessage,
                              key: const ValueKey('calc_error_text'),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: colors.errorFg,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],

                const SizedBox(height: AppSpacing.sm + 4),

                // 4×5 tactile keypad grid
                _buildKeypadRow([
                  _CalcKey(
                    key: const ValueKey('calc_key_ac'),
                    label: 'AC',
                    semanticLabel: AppStrings.calculatorClearAllTooltip,
                    variant: _CalcKeyVariant.destructive,
                    onTap: _onClearAll,
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_backspace'),
                    icon: Icons.backspace_outlined,
                    semanticLabel: AppStrings.calculatorBackspaceTooltip,
                    variant: _CalcKeyVariant.utility,
                    onTap: _onBackspace,
                    onLongPress: _onClearAll,
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_percent'),
                    label: '%',
                    semanticLabel: AppStrings.calculatorPercentTooltip,
                    variant: _CalcKeyVariant.info,
                    onTap: _onPercent,
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_div'),
                    label: '÷',
                    semanticLabel: AppStrings.calculatorDivideTooltip,
                    variant: _CalcKeyVariant.operator,
                    isActive: activeOp == CalculatorOperator.divide,
                    onTap: () => _onOperator(CalculatorOperator.divide),
                  ),
                ]),
                const SizedBox(height: AppSpacing.sm),
                _buildKeypadRow([
                  _CalcKey(
                    key: const ValueKey('calc_key_7'),
                    label: '7',
                    onTap: () => _onDigit('7'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_8'),
                    label: '8',
                    onTap: () => _onDigit('8'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_9'),
                    label: '9',
                    onTap: () => _onDigit('9'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_mul'),
                    label: '×',
                    semanticLabel: AppStrings.calculatorMultiplyTooltip,
                    variant: _CalcKeyVariant.operator,
                    isActive: activeOp == CalculatorOperator.multiply,
                    onTap: () => _onOperator(CalculatorOperator.multiply),
                  ),
                ]),
                const SizedBox(height: AppSpacing.sm),
                _buildKeypadRow([
                  _CalcKey(
                    key: const ValueKey('calc_key_4'),
                    label: '4',
                    onTap: () => _onDigit('4'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_5'),
                    label: '5',
                    onTap: () => _onDigit('5'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_6'),
                    label: '6',
                    onTap: () => _onDigit('6'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_sub'),
                    label: '−',
                    semanticLabel: AppStrings.calculatorSubtractTooltip,
                    variant: _CalcKeyVariant.operator,
                    isActive: activeOp == CalculatorOperator.subtract,
                    onTap: () => _onOperator(CalculatorOperator.subtract),
                  ),
                ]),
                const SizedBox(height: AppSpacing.sm),
                _buildKeypadRow([
                  _CalcKey(
                    key: const ValueKey('calc_key_1'),
                    label: '1',
                    onTap: () => _onDigit('1'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_2'),
                    label: '2',
                    onTap: () => _onDigit('2'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_3'),
                    label: '3',
                    onTap: () => _onDigit('3'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_add'),
                    label: '+',
                    semanticLabel: AppStrings.calculatorAddTooltip,
                    variant: _CalcKeyVariant.operator,
                    isActive: activeOp == CalculatorOperator.add,
                    onTap: () => _onOperator(CalculatorOperator.add),
                  ),
                ]),
                const SizedBox(height: AppSpacing.sm),
                _buildKeypadRow([
                  _CalcKey(
                    key: const ValueKey('calc_key_00'),
                    label: '00',
                    semanticLabel: AppStrings.calculatorDoubleZeroTooltip,
                    onTap: _onDoubleZero,
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_0'),
                    label: '0',
                    onTap: () => _onDigit('0'),
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_dot'),
                    label: '.',
                    semanticLabel: AppStrings.calculatorDecimalTooltip,
                    onTap: _onDecimal,
                  ),
                  _CalcKey(
                    key: const ValueKey('calc_key_eq'),
                    label: '=',
                    semanticLabel: AppStrings.calculatorEqualsTooltip,
                    variant: _CalcKeyVariant.equals,
                    onTap: _onEquals,
                  ),
                ]),

                const SizedBox(height: AppSpacing.md),

                // Primary Apply / Clear Amount CTA
                FilledButton.icon(
                  key: const ValueKey('calc_apply_btn'),
                  onPressed: canApply ? _onApply : null,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                    backgroundColor: isClearing
                        ? colors.surfaceVariant
                        : colors.actionPrimaryBg,
                    foregroundColor: isClearing
                        ? colors.textPrimary
                        : AppColors.white,
                    disabledBackgroundColor: colors.actionDisabledBg,
                    disabledForegroundColor: colors.actionDisabledFg,
                    shape: RoundedRectangleBorder(
                      borderRadius: AppRadius.roundedFull,
                      side: isClearing
                          ? BorderSide(color: colors.borderStrong)
                          : BorderSide.none,
                    ),
                  ),
                  icon: Icon(
                    isClearing ? Icons.backspace_outlined : Icons.check_rounded,
                    size: 19,
                  ),
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      applyLabel,
                      maxLines: 1,
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: canApply
                            ? (isClearing
                                  ? colors.textPrimary
                                  : AppColors.white)
                            : colors.actionDisabledFg,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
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

  Widget _buildKeypadRow(List<Widget> keys) {
    return Row(
      children: [
        for (var i = 0; i < keys.length; i++) ...[
          if (i > 0) const SizedBox(width: AppSpacing.sm),
          Expanded(child: keys[i]),
        ],
      ],
    );
  }

  Color _softBgForIcon(AppSemanticColors colors, Color fg) {
    if (fg == colors.secondaryFg) {
      return colors.secondarySoftBg;
    }
    if (fg == colors.infoFg) {
      return colors.infoSoftBg;
    }
    if (fg == colors.tealFg) {
      return colors.tealSoftBg;
    }
    if (fg == colors.warningFg) {
      return colors.warningSoftBg;
    }
    if (fg == colors.errorFg) {
      return colors.errorSoftBg;
    }
    if (fg == colors.successFg) {
      return colors.successSoftBg;
    }
    return colors.primarySoftBg;
  }

  Color _borderForIcon(AppSemanticColors colors, Color fg) {
    if (fg == colors.secondaryFg) {
      return colors.secondaryBorder;
    }
    if (fg == colors.infoFg) {
      return colors.infoBorder;
    }
    if (fg == colors.tealFg) {
      return colors.tealBorder;
    }
    if (fg == colors.warningFg) {
      return colors.warningBorder;
    }
    if (fg == colors.errorFg) {
      return colors.errorBorder;
    }
    if (fg == colors.successFg) {
      return colors.successBorder;
    }
    return colors.primaryBorder;
  }
}

enum _CalcKeyVariant { digit, utility, info, operator, equals, destructive }

class _CalcKey extends StatefulWidget {
  const new({
    required this.onTap,
    this.label,
    this.icon,
    this.semanticLabel,
    this.variant = _CalcKeyVariant.digit,
    this.isActive = false,
    this.onLongPress,
    super.key,
  });

  final String? label;
  final IconData? icon;
  final String? semanticLabel;
  final _CalcKeyVariant variant;
  final bool isActive;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  State<_CalcKey> createState() => _CalcKeyState();
}

class _CalcKeyState extends State<_CalcKey> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final colors = AppSemanticColors.of(context);

    final (bg, fg, borderColor, borderWidth) = switch (widget.variant) {
      _CalcKeyVariant.digit => (
        colors.inputFill,
        colors.textPrimary,
        colors.border,
        1.2,
      ),
      _CalcKeyVariant.utility => (
        colors.surfaceVariant,
        colors.textPrimary,
        colors.border,
        1.0,
      ),
      _CalcKeyVariant.info => (
        colors.infoSoftBg,
        colors.infoFg,
        colors.infoBorder,
        1.0,
      ),
      _CalcKeyVariant.operator => (
        colors.primarySoftBg,
        colors.primaryFg,
        widget.isActive ? colors.primaryFg : colors.primaryBorder,
        widget.isActive ? 1.8 : 1.0,
      ),
      _CalcKeyVariant.equals => (
        colors.tealSoftBg,
        colors.tealFg,
        colors.tealBorder,
        1.2,
      ),
      _CalcKeyVariant.destructive => (
        colors.errorSoftBg,
        colors.errorFg,
        colors.errorBorder,
        1.0,
      ),
    };

    final isBoldSymbol =
        widget.variant == _CalcKeyVariant.operator ||
        widget.variant == _CalcKeyVariant.equals ||
        widget.variant == _CalcKeyVariant.info;

    return Semantics(
      button: true,
      label: widget.semanticLabel ?? widget.label ?? '',
      selected: widget.isActive,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        child: AnimatedScale(
          scale: (_pressed && !reduceMotion) ? 0.95 : 1,
          duration: const Duration(milliseconds: 80),
          child: Container(
            height: 52,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: AppRadius.roundedMd,
              border: Border.all(color: borderColor, width: borderWidth),
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: AppRadius.roundedMd,
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                child: Center(
                  child: widget.icon != null
                      ? Icon(widget.icon, size: 21, color: fg)
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            widget.label ?? '',
                            maxLines: 1,
                            style: AppTypography.titleLarge.copyWith(
                              fontSize: isBoldSymbol ? 22 : 19,
                              fontWeight:
                                  widget.variant == _CalcKeyVariant.digit
                                  ? FontWeight.w700
                                  : FontWeight.w800,
                              color: fg,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
