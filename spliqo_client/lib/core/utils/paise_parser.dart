import 'package:spliqo/domain/allocation/allocation.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';

/// Maximum individual bill items allowed per session (`shared/limits.json`).
const int maxItemsPerSession = 200;

/// Maximum item name length (`shared/limits.json`).
const int maxItemNameLength = 80;

/// Maximum quantity per grouped line item in the Food Bill form.
const int maxLineItemQuantity = 50;

/// Maximum GST basis points (100.00% = 10000 bps).
const int maxGstBps = 10000;

/// Standard Indian restaurant GST slabs in basis points (1% = 100 bps).
const List<int> standardGstSlabsBps = [0, 500, 1200, 1800];

final RegExp _digitsOnlyRe = RegExp(r'^\d+$');
final RegExp _trailingUnitRe = RegExp(r'^(.+?)\s+#(\d+)$');

/// Pure integer currency and percentage utilities for the Food Bill form.
///
/// MONEY: Zero floats (`double`, `num`, `double.parse`, `toDouble`) are used
/// anywhere in this file. Every rupee amount is parsed and formatted as integer
/// paise, and every percentage is represented as integer basis points (bps).
abstract final class PaiseParser {
  /// Parses a user-entered rupee string (e.g. `"1,250.50"`) into integer paise.
  ///
  /// Returns `null` when empty, malformed, containing non-digit characters,
  /// exceeding [maxPaise], or violating [allowZero] / [allowNegative].
  static int? parseRupeesToPaise(
    String raw, {
    bool allowZero = false,
    bool allowNegative = false,
    int maxPaise = maxReceiptTotalPaise,
  }) {
    var cleaned = raw.trim().replaceAll(',', '').replaceAll('₹', '').trim();
    if (cleaned.isEmpty) {
      return null;
    }

    var isNegative = false;
    if (cleaned.startsWith('-')) {
      if (!allowNegative) {
        return null;
      }
      isNegative = true;
      cleaned = cleaned.substring(1).trim();
    } else if (cleaned.startsWith('+')) {
      cleaned = cleaned.substring(1).trim();
    }

    if (cleaned.isEmpty) {
      return null;
    }

    final parts = cleaned.split('.');
    if (parts.length > 2) {
      return null;
    }

    final rupeePart = parts[0].isEmpty ? '0' : parts[0];
    if (!_digitsOnlyRe.hasMatch(rupeePart)) {
      return null;
    }

    var paisePart = 0;
    if (parts.length == 2) {
      final frac = parts[1];
      if (frac.isNotEmpty) {
        if (frac.length > 2 || !_digitsOnlyRe.hasMatch(frac)) {
          return null;
        }
        paisePart = int.parse(frac.padRight(2, '0'));
      }
    }

    final rupees = int.tryParse(rupeePart);
    if (rupees == null || rupees > maxPaise ~/ 100 + 1) {
      return null;
    }

    final magnitude = (rupees * 100) + paisePart;
    if (magnitude > maxPaise) {
      return null;
    }
    if (magnitude == 0 && !allowZero) {
      return null;
    }

    return isNegative ? -magnitude : magnitude;
  }

  /// Formats integer paise into an editable plain decimal string (no ₹ symbol).
  ///
  /// Example: `42650 -> "426.50"`, `-45 -> "-0.45"`, `0 -> "0.00"`.
  static String formatEditablePaise(int paise) {
    final isNeg = paise < 0;
    final abs = paise.abs();
    final rupees = abs ~/ 100;
    final frac = (abs % 100).toString().padLeft(2, '0');
    return isNeg ? '-$rupees.$frac' : '$rupees.$frac';
  }

  /// Parses a percentage string (e.g. `"5"`, `"2.5"`, `"18.00"`) into integer
  /// basis points (`0..10000`, where `5% = 500 bps`).
  static int? parsePercentToBps(String raw) {
    final cleaned = raw.trim().replaceAll('%', '').trim();
    if (cleaned.isEmpty) {
      return null;
    }

    final parts = cleaned.split('.');
    if (parts.length > 2) {
      return null;
    }

    final wholePart = parts[0].isEmpty ? '0' : parts[0];
    if (!_digitsOnlyRe.hasMatch(wholePart)) {
      return null;
    }

    var fracBps = 0;
    if (parts.length == 2 && parts[1].isNotEmpty) {
      final frac = parts[1];
      if (frac.length > 2 || !_digitsOnlyRe.hasMatch(frac)) {
        return null;
      }
      fracBps = int.parse(frac.padRight(2, '0'));
    }

    final whole = int.tryParse(wholePart);
    if (whole == null || whole > 100) {
      return null;
    }

    final bps = (whole * 100) + fracBps;
    if (bps < 0 || bps > maxGstBps) {
      return null;
    }
    return bps;
  }

  /// Formats integer basis points cleanly (e.g. `500 -> "5%"`, `250 -> "2.5%"`).
  static String formatBpsLabel(int bps) {
    final whole = bps ~/ 100;
    final frac = bps % 100;
    if (frac == 0) {
      return '$whole%';
    }
    final fracStr = frac
        .toString()
        .padLeft(2, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '$whole.$fracStr%';
  }

  /// Computes `round_half_up(basePaise * bps / 10000)` using pure integer math.
  ///
  /// Max intermediate product: `10^7 * 10^4 = 10^11 << 2^53`.
  static int calculatePercentagePaise({
    required int basePaise,
    required int bps,
  }) {
    if (basePaise <= 0 || bps <= 0) {
      return 0;
    }
    return (basePaise * bps + 5000) ~/ 10000;
  }

  /// Expands grouped [FoodDraftLineItem] rows into 1-unit backend DTO payloads.
  ///
  /// MONEY: Multi-quantity totals are divided using [splitExact] so expanded
  /// unit prices sum exactly to the line total with zero rounding drift.
  static List<Map<String, Object>> expandDraftItemsForApi(
    List<FoodDraftLineItem> items,
  ) {
    final expanded = <Map<String, Object>>[];
    var position = 0;

    for (final item in items) {
      final baseName = item.name.trim();
      final lineTotal = item.lineTotalPaise;
      if (item.quantity <= 1) {
        expanded.add({
          'name': _truncate(baseName, maxItemNameLength),
          'price_paise': lineTotal,
          'position': position++,
        });
        continue;
      }

      final weights = <String, int>{
        for (var i = 0; i < item.quantity; i++) i.toString().padLeft(4, '0'): 1,
      };
      final shares = splitExact(lineTotal, weights);
      for (var i = 0; i < item.quantity; i++) {
        final key = i.toString().padLeft(4, '0');
        final suffix = ' #${i + 1}';
        final maxBase = maxItemNameLength - suffix.length;
        final unitName = '${_truncate(baseName, maxBase).trimRight()}$suffix';
        expanded.add({
          'name': unitName,
          'price_paise': shares[key]!,
          'position': position++,
        });
      }
    }

    return expanded;
  }

  /// Groups consecutive expanded bill items (`"Garlic Naan #1"`, `"Garlic Naan #2"`)
  /// back into editable [FoodDraftLineItem] rows.
  static List<FoodDraftLineItem> groupExpandedBillItems(
    List<BillItemModel> items,
  ) {
    final grouped = <FoodDraftLineItem>[];
    var i = 0;
    var seq = 0;

    while (i < items.length) {
      final current = items[i];
      final match = _trailingUnitRe.firstMatch(current.name);
      if (match == null || match.group(2) != '1') {
        grouped.add(
          FoodDraftLineItem(
            localId: 'loaded_${seq++}',
            name: current.name,
            quantity: 1,
            unitPricePaise: current.pricePaise,
          ),
        );
        i++;
        continue;
      }

      final baseName = match.group(1)!.trim();
      var totalPaise = current.pricePaise;
      var count = 1;
      var j = i + 1;

      while (j < items.length) {
        final nextMatch = _trailingUnitRe.firstMatch(items[j].name);
        if (nextMatch != null &&
            nextMatch.group(1)!.trim() == baseName &&
            nextMatch.group(2) == '${count + 1}') {
          totalPaise += items[j].pricePaise;
          count++;
          j++;
        } else {
          break;
        }
      }

      final unitPaise = totalPaise ~/ count;
      final isExactMultiple = unitPaise * count == totalPaise;
      grouped.add(
        FoodDraftLineItem(
          localId: 'loaded_${seq++}',
          name: baseName,
          quantity: count,
          unitPricePaise: unitPaise,
          overrideLineTotalPaise: isExactMultiple ? null : totalPaise,
        ),
      );
      i = j;
    }

    return grouped;
  }

  static String _truncate(String value, int maxLen) {
    if (value.length <= maxLen) {
      return value;
    }
    return value.substring(0, maxLen);
  }
}
