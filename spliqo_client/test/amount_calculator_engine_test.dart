import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/utils/amount_calculator_engine.dart';
import 'package:spliqo/domain/allocation/allocation.dart';

void _type(AmountCalculatorEngine engine, String expr) {
  for (var i = 0; i < expr.length; i++) {
    final ch = expr[i];
    if (ch == ' ') {
      continue;
    }
    switch (ch) {
      case '.':
        engine.inputDecimal();
      case '+':
        engine.inputOperator(CalculatorOperator.add);
      case '-':
        engine.inputOperator(CalculatorOperator.subtract);
      case '*':
        engine.inputOperator(CalculatorOperator.multiply);
      case '/':
        engine.inputOperator(CalculatorOperator.divide);
      case '%':
        engine.inputPercent();
      default:
        engine.inputDigit(ch);
    }
  }
}

void main() {
  group('AmountCalculatorEngine basic arithmetic', () {
    test('addition, subtraction, multiplication, division', () {
      final add = AmountCalculatorEngine();
      _type(add, '120+80.50');
      expect(add.evaluate().paise, 20050);

      final sub = AmountCalculatorEngine();
      _type(sub, '500-125.25');
      expect(sub.evaluate().paise, 37475);

      final mul = AmountCalculatorEngine();
      _type(mul, '33.33*3');
      expect(mul.evaluate().paise, 9999);

      final div = AmountCalculatorEngine();
      _type(div, '100/4');
      expect(div.evaluate().paise, 2500);
    });

    test('operator precedence evaluates multiply/divide before add/sub', () {
      final engine = AmountCalculatorEngine();
      _type(engine, '100+20*3');
      expect(engine.evaluate().paise, 16000);

      final engine2 = AmountCalculatorEngine();
      _type(engine2, '200-100/2+10');
      expect(engine2.evaluate().paise, 16000);
    });

    test('exact half-up rounding to integer paise', () {
      final third = AmountCalculatorEngine();
      _type(third, '100/3');
      expect(third.evaluate().paise, 3333);

      final twoThirds = AmountCalculatorEngine();
      _type(twoThirds, '200/3');
      expect(twoThirds.evaluate().paise, 6667);

      // 0.005 * 1 = 0.005 -> rounds half-up to ₹0.01 (1 paisa).
      final halfPaisa = AmountCalculatorEngine();
      _type(halfPaisa, '1/200');
      expect(halfPaisa.evaluate().paise, 1);
    });

    test('percentage handling after +, -, *, and standalone', () {
      final addGst = AmountCalculatorEngine();
      _type(addGst, '500+18%');
      expect(addGst.evaluate().paise, 59000);

      final discount = AmountCalculatorEngine();
      _type(discount, '500-10%');
      expect(discount.evaluate().paise, 45000);

      final mulPct = AmountCalculatorEngine();
      _type(mulPct, '500*18%');
      expect(mulPct.evaluate().paise, 9000);

      final standalone = AmountCalculatorEngine();
      _type(standalone, '18%');
      expect(standalone.evaluate().paise, 18);
    });

    test('trailing operator is tolerated during live preview', () {
      final engine = AmountCalculatorEngine();
      _type(engine, '120+');
      final eval = engine.evaluate();
      expect(eval.isValid, isTrue);
      expect(eval.paise, 12000);
      expect(eval.hasOperator, isTrue);
      expect(engine.trailingOperator, CalculatorOperator.add);
    });

    test('consecutive operators replace the previous operator', () {
      final engine = AmountCalculatorEngine()
        ..inputDigit('1')
        ..inputDigit('0')
        ..inputDigit('0')
        ..inputOperator(CalculatorOperator.add)
        ..inputOperator(CalculatorOperator.multiply)
        ..inputDigit('3');
      expect(engine.displayExpression, '100 × 3');
      expect(engine.evaluate().paise, 30000);
    });

    test('commitEquals collapses expression for chaining', () {
      final engine = AmountCalculatorEngine();
      _type(engine, '120+30');
      final first = engine.commitEquals();
      expect(first.paise, 15000);
      expect(engine.displayExpression, '150');
      expect(engine.hasOperator, isFalse);

      _type(engine, '*2');
      expect(engine.evaluate().paise, 30000);
    });
  });

  group('AmountCalculatorEngine editing state', () {
    test('digit replaces initial value; operator continues from initial', () {
      final replace = AmountCalculatorEngine(initialText: '240.00')
        ..inputDigit('5');
      expect(replace.displayExpression, '5');
      expect(replace.evaluate().paise, 500);

      final cont = AmountCalculatorEngine(initialText: '240.00')
        ..inputOperator(CalculatorOperator.add)
        ..inputDigit('6')
        ..inputDigit('0');
      expect(cont.displayExpression, '240 + 60');
      expect(cont.evaluate().paise, 30000);

      final back = AmountCalculatorEngine(initialText: '240.00')..backspace();
      expect(back.displayExpression, '24');
      expect(back.evaluate().paise, 2400);
    });

    test(
      'double zero behaves smartly on empty, zero, integer, and decimal',
      () {
        final e1 = AmountCalculatorEngine()..inputDoubleZero();
        expect(e1.displayExpression, '0');

        e1
          ..inputDigit('5')
          ..inputDoubleZero();
        expect(e1.displayExpression, '500');

        final e2 = AmountCalculatorEngine();
        _type(e2, '12.');
        e2.inputDoubleZero();
        expect(e2.displayExpression, '12.00');
        e2.inputDigit('5');
        expect(e2.displayExpression, '12.00'); // decimal cap = 2
      },
    );

    test('clearAll empties expression', () {
      final engine = AmountCalculatorEngine(initialText: '99.50')..clearAll();
      expect(engine.isEmpty, isTrue);
      expect(engine.evaluate().isEmpty, isTrue);
    });
  });

  group('AmountCalculatorEngine validation and bounds', () {
    test('division by zero returns error', () {
      final engine = AmountCalculatorEngine();
      _type(engine, '100/0');
      final eval = engine.evaluate();
      expect(eval.isValid, isFalse);
      expect(eval.error, CalculatorError.divisionByZero);
    });

    test('negative result returns error when disallowing negatives', () {
      final engine = AmountCalculatorEngine();
      _type(engine, '50-120');
      final eval = engine.evaluate();
      expect(eval.isValid, isFalse);
      expect(eval.error, CalculatorError.negativeResult);
    });

    test('maxReceiptTotalPaise boundary and overflow', () {
      final ok = AmountCalculatorEngine();
      _type(ok, '100000');
      expect(ok.evaluate().isValid, isTrue);
      expect(ok.evaluate().paise, maxReceiptTotalPaise);

      final over = AmountCalculatorEngine();
      _type(over, '100000+0.01');
      final eval = over.evaluate();
      expect(eval.isValid, isFalse);
      expect(eval.error, CalculatorError.exceedsLimit);
    });

    test('custom maxPaise is enforced (e.g. Round Off)', () {
      final engine = AmountCalculatorEngine(maxPaise: 999999);
      _type(engine, '10000');
      expect(engine.evaluate().error, CalculatorError.exceedsLimit);
    });
  });
}
