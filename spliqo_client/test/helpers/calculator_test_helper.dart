import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_dialog.dart'
    show AmountCalculatorDialog;

/// Opens the [AmountCalculatorDialog] by tapping [fieldFinder], enters
/// [expression] using the keypad keys, and taps the Apply button.
///
/// Supports digits (`0`–`9`), `.`, `+`, `-`/`−`, `*`/`×`, `/`/`÷`, `%`, `=`.
Future<void> enterAmountViaCalculator(
  WidgetTester tester,
  Finder fieldFinder,
  String expression,
) async {
  await tester.ensureVisible(fieldFinder);
  await tester.tap(fieldFinder);
  await tester.pumpAndSettle();

  expect(
    find.byKey(const ValueKey('amount_calculator_dialog')),
    findsOneWidget,
  );

  // Clear any existing value first so replacement matches enterText semantics.
  await tester.tap(find.byKey(const ValueKey('calc_key_ac')));
  await tester.pump();

  final trimmed = expression.trim();
  for (var i = 0; i < trimmed.length; i++) {
    final ch = trimmed[i];
    if (ch == ' ' || ch == ',') {
      continue;
    }
    final keyName = switch (ch) {
      '.' => 'calc_key_dot',
      '+' => 'calc_key_add',
      '-' || '−' => 'calc_key_sub',
      '*' || '×' => 'calc_key_mul',
      '/' || '÷' => 'calc_key_div',
      '%' => 'calc_key_percent',
      '=' => 'calc_key_eq',
      _ => 'calc_key_$ch',
    };
    await tester.tap(find.byKey(ValueKey(keyName)));
    await tester.pump();
  }

  final applyBtn = find.byKey(const ValueKey('calc_apply_btn'));
  await tester.ensureVisible(applyBtn);
  await tester.tap(applyBtn);
  await tester.pumpAndSettle();
}
