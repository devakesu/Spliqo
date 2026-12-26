import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_dialog.dart';
import 'package:spliqo/presentation/widgets/amount_calculator_field.dart';

Widget _wrap({
  required Widget child,
  ThemeData? theme,
  TextScaler textScaler = TextScaler.noScaling,
}) {
  return MaterialApp(
    theme: theme ?? AppTheme.lightTheme,
    home: MediaQuery(
      data: MediaQueryData(textScaler: textScaler),
      child: Scaffold(
        body: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'tapping AmountCalculatorField opens popup, computes 120 + 80, applies 200.00',
    (tester) async {
      final controller = TextEditingController(text: '50.00');
      addTearDown(controller.dispose);
      String? lastChanged;
      var submittedCount = 0;

      await tester.pumpWidget(
        _wrap(
          child: AmountCalculatorField(
            fieldKey: const ValueKey('test_amount_field'),
            controller: controller,
            calculatorTitle: 'Unit Price',
            allowZero: false,
            allowEmpty: false,
            decoration: const InputDecoration(
              labelText: 'Unit Price',
              prefixText: '₹ ',
            ),
            onChanged: (val) => lastChanged = val,
            onSubmitted: () => submittedCount++,
          ),
        ),
      );

      await tester.tap(find.byKey(const ValueKey('test_amount_field')));
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('amount_calculator_dialog')),
        findsOneWidget,
      );
      // Initial value displayed.
      expect(find.text('₹50.00'), findsOneWidget);

      // Typing a digit replaces initial value: 120 + 80
      await tester.tap(find.byKey(const ValueKey('calc_key_1')));
      await tester.tap(find.byKey(const ValueKey('calc_key_2')));
      await tester.tap(find.byKey(const ValueKey('calc_key_0')));
      await tester.tap(find.byKey(const ValueKey('calc_key_add')));
      await tester.tap(find.byKey(const ValueKey('calc_key_8')));
      await tester.tap(find.byKey(const ValueKey('calc_key_0')));
      await tester.pump();

      expect(find.text('₹200.00'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('calc_apply_btn')));
      await tester.pumpAndSettle();

      expect(controller.text, '200.00');
      expect(lastChanged, '200.00');
      expect(submittedCount, 1);
      expect(
        find.byKey(const ValueKey('amount_calculator_dialog')),
        findsNothing,
      );
    },
  );

  testWidgets('optional field supports AC -> Clear Amount', (tester) async {
    final controller = TextEditingController(text: '75.00');
    addTearDown(controller.dispose);
    String? lastChanged;

    await tester.pumpWidget(
      _wrap(
        child: AmountCalculatorField(
          fieldKey: const ValueKey('opt_amount_field'),
          controller: controller,
          calculatorTitle: 'Service Charge',
          allowZero: false,
          onChanged: (val) => lastChanged = val,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('opt_amount_field')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('calc_key_ac')));
    await tester.pump();

    expect(find.text('Clear Amount'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('calc_apply_btn')));
    await tester.pumpAndSettle();

    expect(controller.text, '');
    expect(lastChanged, '');
  });

  testWidgets('allowZero: false shows inline error and disables Apply on 0', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        child: const AmountCalculatorDialog(
          title: 'Fare per ticket',
          allowZero: false,
          allowEmpty: false,
        ),
      ),
    );

    await tester.tap(find.byKey(const ValueKey('calc_key_0')));
    await tester.pump();

    expect(find.byKey(const ValueKey('calc_error_text')), findsOneWidget);
    final btn = tester.widget<FilledButton>(
      find.byKey(const ValueKey('calc_apply_btn')),
    );
    expect(btn.onPressed, isNull);
  });

  testWidgets('renders cleanly in dark theme and 1.5x text scale on 375x667', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      _wrap(
        theme: AppTheme.darkTheme,
        textScaler: const TextScaler.linear(1.5),
        child: const AmountCalculatorDialog(
          title: 'Parking / Waiting / Other',
          initialText: '1250.50',
          icon: Icons.local_parking_rounded,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(
      find.byKey(const ValueKey('amount_calculator_dialog')),
      findsOneWidget,
    );
  });
}
