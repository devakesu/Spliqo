import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/domain/subscriptions/subscription_calculator.dart';

void main() {
  group('computeNextRunDate', () {
    test('clamps billing day 31 across Feb and snaps back to Mar 31', () {
      final feb = computeNextRunDate(
        anchor: DateTime.utc(2027, 1, 31),
        cadence: SubscriptionCadence.monthly,
        billingDay: 31,
      );
      expect(feb, DateTime.utc(2027, 2, 28));

      final mar = computeNextRunDate(
        anchor: feb,
        cadence: SubscriptionCadence.monthly,
        billingDay: 31,
      );
      expect(mar, DateTime.utc(2027, 3, 31));
    });

    test('handles leap year 2028 correctly', () {
      expect(
        computeNextRunDate(
          anchor: DateTime.utc(2028, 1, 31),
          cadence: SubscriptionCadence.monthly,
          billingDay: 31,
        ),
        DateTime.utc(2028, 2, 29),
      );
      expect(
        computeNextRunDate(
          anchor: DateTime.utc(2028, 2, 29),
          cadence: SubscriptionCadence.yearly,
          billingDay: 29,
        ),
        DateTime.utc(2029, 2, 28),
      );
    });

    test('supports bimonthly and quarterly cadences', () {
      expect(
        computeNextRunDate(
          anchor: DateTime.utc(2026, 12, 31),
          cadence: SubscriptionCadence.bimonthly,
          billingDay: 31,
        ),
        DateTime.utc(2027, 2, 28),
      );
      expect(
        computeNextRunDate(
          anchor: DateTime.utc(2026, 11, 30),
          cadence: SubscriptionCadence.quarterly,
          billingDay: 30,
        ),
        DateTime.utc(2027, 2, 28),
      );
    });
  });

  group('formatCycleKey', () {
    test('formats monthly, quarterly, and yearly keys', () {
      expect(
        formatCycleKey(
          runDate: DateTime.utc(2026, 12, 15),
          cadence: SubscriptionCadence.monthly,
        ),
        '2026-12',
      );
      expect(
        formatCycleKey(
          runDate: DateTime.utc(2026, 10),
          cadence: SubscriptionCadence.quarterly,
        ),
        '2026-Q4',
      );
      expect(
        formatCycleKey(
          runDate: DateTime.utc(2027, 6),
          cadence: SubscriptionCadence.yearly,
        ),
        '2027',
      );
    });
  });

  group('calculateSubscriptionSplit', () {
    test('matches backend equal tie-break and weighted ratios', () {
      const a = '33333333-3333-3333-3333-333333333301';
      const b = '33333333-3333-3333-3333-333333333302';
      const c = '33333333-3333-3333-3333-333333333303';

      final equalSplit = calculateSubscriptionSplit(
        totalPaise: 64900,
        splitRule: SubscriptionSplitRule.equal,
        memberValues: {a: 1, b: 1, c: 1},
      );
      expect(equalSplit, {a: 21634, b: 21633, c: 21633});

      final weightSplit = calculateSubscriptionSplit(
        totalPaise: 90000,
        splitRule: SubscriptionSplitRule.weight,
        memberValues: {a: 30, b: 15, c: 0},
      );
      expect(weightSplit, {a: 60000, b: 30000, c: 0});

      final fixedSplit = calculateSubscriptionSplit(
        totalPaise: 50000,
        splitRule: SubscriptionSplitRule.fixedPaise,
        memberValues: {a: 30000, b: 20000},
      );
      expect(fixedSplit, {a: 30000, b: 20000});
    });

    test('rejects mismatched fixed shares and zero total weight', () {
      expect(
        () => calculateSubscriptionSplit(
          totalPaise: 50000,
          splitRule: SubscriptionSplitRule.fixedPaise,
          memberValues: {'a': 20000, 'b': 20000},
        ),
        throwsArgumentError,
      );
      expect(
        () => calculateSubscriptionSplit(
          totalPaise: 10000,
          splitRule: SubscriptionSplitRule.weight,
          memberValues: {'a': 0, 'b': 0},
        ),
        throwsArgumentError,
      );
    });
  });
}
