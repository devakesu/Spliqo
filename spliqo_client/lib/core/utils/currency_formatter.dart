/// Centralized currency formatter strictly enforcing Section 15.3 of Standards:
/// 1. Amounts arrive as integers in paise (never floats).
/// 2. Single formatter produces all displayed amounts (no ad-hoc interpolation).
/// 3. Strict differentiation between Estimated and Final amounts.
class CurrencyFormatter {
  new _();

  /// Format integer paise into Indian Rupee currency string using pure integer
  /// and string arithmetic (zero floats), e.g. 42650 -> "₹426.50".
  // MONEY: Keep formatting strictly integer/string based so no float rounding
  // ever enters the money path (STANDARDS.md §§4.1.1 & 4.1.4).
  static String formatPaise(int paise) {
    final isNegative = paise < 0;
    final rupees = (paise ~/ 100).abs();
    final remPaise = paise.remainder(100).abs();
    final grouped = _formatIndianGrouping(rupees.toString());
    final paiseStr = remPaise.toString().padLeft(2, '0');
    return '${isNegative ? '-' : ''}₹$grouped.$paiseStr';
  }

  /// Groups integer digits in Indian (`en_IN`) style: last 3 digits, then pairs
  /// of 2 from the right (e.g. `100000` -> `1,00,000`).
  static String _formatIndianGrouping(String digits) {
    if (digits.length <= 3) {
      return digits;
    }
    final lastThree = digits.substring(digits.length - 3);
    final leading = digits.substring(0, digits.length - 3);
    final groups = <String>[];
    for (var i = leading.length; i > 0; i -= 2) {
      final start = i - 2 < 0 ? 0 : i - 2;
      groups.add(leading.substring(start, i));
    }
    return '${groups.reversed.join(',')},$lastThree';
  }

  /// Format with explicit prefix/suffix according to lifecycle status.
  static String formatWithStage(int paise, {required bool isFinal}) {
    final formatted = formatPaise(paise);
    return isFinal ? '$formatted (Final)' : '$formatted (Estimated)';
  }
}
