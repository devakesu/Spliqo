import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';

void main() {
  group('PaiseParser integer money utilities', () {
    test('parses rupee inputs cleanly without floats', () {
      expect(PaiseParser.parseRupeesToPaise('426.50'), equals(42650));
      expect(PaiseParser.parseRupeesToPaise('1,250.5'), equals(125050));
      expect(PaiseParser.parseRupeesToPaise('₹ 99'), equals(9900));
      expect(
        PaiseParser.parseRupeesToPaise('0.00', allowZero: true),
        equals(0),
      );
      expect(PaiseParser.parseRupeesToPaise('0.00'), isNull);
      expect(
        PaiseParser.parseRupeesToPaise('-0.45', allowNegative: true),
        equals(-45),
      );
      expect(PaiseParser.parseRupeesToPaise('12.345'), isNull);
      expect(PaiseParser.parseRupeesToPaise('abc'), isNull);
      expect(PaiseParser.parseRupeesToPaise('100000.01'), isNull);
    });

    test('formats editable paise accurately', () {
      expect(PaiseParser.formatEditablePaise(42650), equals('426.50'));
      expect(PaiseParser.formatEditablePaise(5), equals('0.05'));
      expect(PaiseParser.formatEditablePaise(-45), equals('-0.45'));
      expect(PaiseParser.formatEditablePaise(0), equals('0.00'));
    });

    test('parses and computes GST basis points accurately', () {
      expect(PaiseParser.parsePercentToBps('5'), equals(500));
      expect(PaiseParser.parsePercentToBps('2.5'), equals(250));
      expect(PaiseParser.parsePercentToBps('18.00'), equals(1800));
      expect(PaiseParser.parsePercentToBps('101'), isNull);
      expect(PaiseParser.formatBpsLabel(500), equals('5%'));
      expect(PaiseParser.formatBpsLabel(250), equals('2.5%'));
      expect(
        PaiseParser.calculatePercentagePaise(basePaise: 80000, bps: 500),
        equals(4000),
      );
      expect(
        PaiseParser.calculatePercentagePaise(basePaise: 1001, bps: 500),
        equals(50),
      );
    });

    test('expands multi-quantity items via splitExact with zero drift', () {
      final expanded = PaiseParser.expandDraftItemsForApi(const [
        FoodDraftLineItem(
          localId: 'i1',
          name: 'Butter Naan',
          quantity: 3,
          unitPricePaise: 3333,
          overrideLineTotalPaise: 10000,
        ),
        FoodDraftLineItem(
          localId: 'i2',
          name: 'Lassi',
          quantity: 1,
          unitPricePaise: 12000,
        ),
      ]);

      expect(expanded.length, equals(4));
      expect(expanded[0]['name'], equals('Butter Naan #1'));
      expect(expanded[0]['price_paise'], equals(3334));
      expect(expanded[1]['price_paise'], equals(3333));
      expect(expanded[2]['price_paise'], equals(3333));
      expect(expanded[3]['name'], equals('Lassi'));
      expect(expanded[3]['price_paise'], equals(12000));
    });

    test('groups expanded bill items back into editable stepper rows', () {
      final grouped = PaiseParser.groupExpandedBillItems(const [
        BillItemModel(
          id: '1',
          sessionId: 's',
          position: 0,
          name: 'Garlic Naan #1',
          pricePaise: 8000,
        ),
        BillItemModel(
          id: '2',
          sessionId: 's',
          position: 1,
          name: 'Garlic Naan #2',
          pricePaise: 8000,
        ),
        BillItemModel(
          id: '3',
          sessionId: 's',
          position: 2,
          name: 'Paneer Tikka',
          pricePaise: 32000,
        ),
      ]);

      expect(grouped.length, equals(2));
      expect(grouped[0].name, equals('Garlic Naan'));
      expect(grouped[0].quantity, equals(2));
      expect(grouped[0].unitPricePaise, equals(8000));
      expect(grouped[0].lineTotalPaise, equals(16000));
      expect(grouped[1].name, equals('Paneer Tikka'));
      expect(grouped[1].quantity, equals(1));
    });
  });
}
