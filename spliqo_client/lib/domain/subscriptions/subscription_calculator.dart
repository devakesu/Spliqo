/// Pure Dart scheduling and split calculator for Spliqo Subscriptions.
///
/// Mirrors `app/domain/subscriptions.py` (integer paise and integer weights only;
/// zero floats, deterministic Largest Remainder via `splitExact`).
library;

import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/subscription_models.dart';

int _daysInMonth(int year, int month) {
  final firstOfNext = month == 12
      ? DateTime.utc(year + 1)
      : DateTime.utc(year, month + 1);
  return firstOfNext.subtract(const Duration(days: 1)).day;
}

/// Computes the next billing date anchored to the stored [billingDay] (1..31),
/// clamped to the target month's last day so bills on the 31st never drift to
/// the 28th after February.
DateTime computeNextRunDate({
  required DateTime anchor,
  required SubscriptionCadence cadence,
  required int billingDay,
}) {
  if (billingDay < 1 || billingDay > 31) {
    throw ArgumentError.value(billingDay, 'billingDay', 'Must be 1..31');
  }
  final totalMonths = (anchor.year * 12 + (anchor.month - 1)) + cadence.months;
  final targetYear = totalMonths ~/ 12;
  final targetMonth = (totalMonths % 12) + 1;
  final lastDay = _daysInMonth(targetYear, targetMonth);
  final clampedDay = billingDay < lastDay ? billingDay : lastDay;
  return DateTime.utc(targetYear, targetMonth, clampedDay);
}

/// Formats the canonical cycle key (`YYYY-MM`, `YYYY-Q{1..4}`, or `YYYY`).
String formatCycleKey({
  required DateTime runDate,
  required SubscriptionCadence cadence,
}) {
  final year = runDate.year;
  switch (cadence) {
    case SubscriptionCadence.quarterly:
      final quarter = ((runDate.month - 1) ~/ 3) + 1;
      return '$year-Q$quarter';
    case SubscriptionCadence.yearly:
      return '$year';
    case SubscriptionCadence.monthly:
    case SubscriptionCadence.bimonthly:
      final month = runDate.month.toString().padLeft(2, '0');
      return '$year-$month';
  }
}

/// Calculates exact integer-paise shares for a subscription cycle.
///
/// Reuses [splitExact] so tie-breaks and rounding match the backend identically.
Map<String, int> calculateSubscriptionSplit({
  required int totalPaise,
  required SubscriptionSplitRule splitRule,
  required Map<String, int> memberValues,
}) {
  if (totalPaise < 1 || totalPaise > maxReceiptTotalPaise) {
    throw ArgumentError.value(totalPaise, 'totalPaise', 'Out of valid range');
  }
  if (memberValues.isEmpty) {
    throw ArgumentError('At least one active member is required');
  }

  final Map<String, int> result;
  switch (splitRule) {
    case SubscriptionSplitRule.equal:
      result = splitExact(totalPaise, {
        for (final key in memberValues.keys) key: 1,
      });
    case SubscriptionSplitRule.weight:
      final totalWeight = memberValues.values.fold<int>(0, (s, w) => s + w);
      if (memberValues.values.any((w) => w < 0) || totalWeight <= 0) {
        throw ArgumentError('Invalid member weights');
      }
      result = splitExact(totalPaise, memberValues);
    case SubscriptionSplitRule.fixedPaise:
      if (memberValues.values.any((v) => v < 0)) {
        throw ArgumentError('Fixed shares cannot be negative');
      }
      final sum = memberValues.values.fold<int>(0, (s, v) => s + v);
      if (sum != totalPaise) {
        throw ArgumentError('Fixed shares must sum to totalPaise');
      }
      result = Map<String, int>.from(memberValues);
  }
  return result;
}
