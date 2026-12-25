import 'package:spliqo/core/utils/paise_parser.dart';
import 'package:spliqo/domain/allocation/allocation.dart';

/// Maximum integer digits permitted in a single operand.
const int maxCalculatorIntegerDigits = 7;

/// Maximum decimal digits permitted in a single operand.
const int maxCalculatorDecimalDigits = 2;

/// Maximum number of tokens (numbers, operators, percent markers) allowed.
const int maxCalculatorTokens = 24;

/// Validation / evaluation errors produced by [AmountCalculatorEngine].
enum CalculatorError {
  divisionByZero,
  negativeResult,
  exceedsLimit,
  invalidExpression,
}

/// Binary arithmetic operators supported by the amount calculator.
enum CalculatorOperator {
  add('+', '+'),
  subtract('-', '−'),
  multiply('*', '×'),
  divide('/', '÷');

  new(this.raw, this.symbol);

  final String raw;
  final String symbol;

  bool get isHighPrecedence => this == multiply || this == divide;

  static CalculatorOperator? tryFromRaw(String ch) {
    for (final op in values) {
      if (op.raw == ch || op.symbol == ch) {
        return op;
      }
    }
    return null;
  }
}

/// Immutable result of evaluating a calculator expression.
class CalculatorEvaluation {
  const new({
    required this.paise,
    required this.error,
    required this.isEmpty,
    required this.hasOperator,
  });

  /// Exact integer paise result when valid; `null` when empty or erroneous.
  final int? paise;

  /// Error when expression cannot be converted to a valid amount.
  final CalculatorError? error;

  /// True when no digits or operators have been entered.
  final bool isEmpty;

  /// True when the expression contains at least one binary operator or `%`.
  final bool hasOperator;

  bool get isValid => error == null && paise != null;
}

/// Exact arbitrary-precision rational number (`num / den`, `den > 0`).
///
/// MONEY: Strictly `BigInt` numerator and denominator — zero floats anywhere.
class _Rational {
  factory(BigInt num, BigInt den) {
    if (den == BigInt.zero) {
      throw const _DivisionByZeroException();
    }
    if (num == BigInt.zero) {
      return _Rational._(BigInt.zero, BigInt.one);
    }
    var n = num;
    var d = den;
    if (d < BigInt.zero) {
      n = -n;
      d = -d;
    }
    final g = n.abs().gcd(d);
    return _Rational._(n ~/ g, d ~/ g);
  }

  new _(this.num, this.den);

  static final _Rational zero = _Rational._(BigInt.zero, BigInt.one);
  static final _Rational hundred = _Rational._(BigInt.from(100), BigInt.one);

  final BigInt num;
  final BigInt den;

  bool get isNegative => num < BigInt.zero;

  _Rational operator +(_Rational other) =>
      _Rational(num * other.den + other.num * den, den * other.den);

  _Rational operator -(_Rational other) =>
      _Rational(num * other.den - other.num * den, den * other.den);

  _Rational operator *(_Rational other) =>
      _Rational(num * other.num, den * other.den);

  _Rational operator /(_Rational other) {
    if (other.num == BigInt.zero) {
      throw const _DivisionByZeroException();
    }
    return _Rational(num * other.den, den * other.num);
  }

  /// Rounds `this * 100` to nearest integer paise using half-up rounding.
  BigInt toRoundedPaise() {
    final absNum = num.abs();
    // round_half_up((absNum * 100) / den) == (absNum * 200 + den) ~/ (den * 2)
    final rounded = (absNum * BigInt.from(200) + den) ~/ (den * BigInt.from(2));
    return isNegative ? -rounded : rounded;
  }
}

class _DivisionByZeroException implements Exception {
  const new();
}

sealed class _CalcToken {
  const new();
}

final class _NumberToken extends _CalcToken {
  const new(this.text, {this.isPercent = false});

  final String text;
  final bool isPercent;

  _NumberToken copyWith({String? text, bool? isPercent}) =>
      _NumberToken(text ?? this.text, isPercent: isPercent ?? this.isPercent);
}

final class _OpToken extends _CalcToken {
  const new(this.op);

  final CalculatorOperator op;
}

/// Pure integer/rational expression evaluator and stateful editor for the
/// Spliqo amount calculator popup.
///
/// MONEY: Zero `double`, `num`, `toDouble()`, or `double.parse()` calls.
/// All arithmetic uses exact `BigInt` rationals with half-up rounding to
/// integer paise at the final boundary only.
class AmountCalculatorEngine {
  new({
    String initialText = '',
    this.maxPaise = maxReceiptTotalPaise,
    this.allowNegative = false,
  }) {
    _seedFromInitial(initialText);
  }

  final int maxPaise;
  final bool allowNegative;

  final List<_CalcToken> _tokens = [];
  bool _isInitialValue = false;

  void _seedFromInitial(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return;
    }
    final parsed = PaiseParser.parseRupeesToPaise(
      trimmed,
      allowZero: true,
      allowNegative: allowNegative,
      maxPaise: maxPaise,
    );
    if (parsed == null) {
      return;
    }
    _tokens.add(_NumberToken(_formatCompactRupees(parsed)));
    _isInitialValue = true;
  }

  /// True when the calculator currently holds no input.
  bool get isEmpty => _tokens.isEmpty;

  /// True when the user has entered a binary operator or `%`.
  bool get hasOperator =>
      _tokens.any((t) => t is _OpToken || (t is _NumberToken && t.isPercent));

  /// The trailing operator if the expression ends with one, else `null`.
  CalculatorOperator? get trailingOperator {
    if (_tokens.isEmpty) {
      return null;
    }
    final last = _tokens.last;
    return last is _OpToken ? last.op : null;
  }

  /// Formatted expression string for display (with spaces around operators).
  String get displayExpression {
    if (_tokens.isEmpty) {
      return '';
    }
    final buffer = StringBuffer();
    for (var i = 0; i < _tokens.length; i++) {
      final token = _tokens[i];
      if (token is _NumberToken) {
        buffer.write(token.text);
        if (token.isPercent) {
          buffer.write('%');
        }
      } else if (token is _OpToken) {
        buffer.write(' ${token.op.symbol} ');
      }
    }
    return buffer.toString();
  }

  /// Appends a single digit (`'0'`..`'9'`).
  void inputDigit(String digit) {
    if (digit.length != 1 ||
        digit.codeUnitAt(0) < 48 ||
        digit.codeUnitAt(0) > 57) {
      return;
    }
    if (_isInitialValue) {
      _tokens
        ..clear()
        ..add(_NumberToken(digit));
      _isInitialValue = false;
      return;
    }

    if (_tokens.isEmpty || _tokens.last is _OpToken) {
      if (_tokens.length >= maxCalculatorTokens) {
        return;
      }
      _tokens.add(_NumberToken(digit));
      return;
    }

    final last = _tokens.last as _NumberToken;
    if (last.isPercent) {
      // Implicitly ignore digits directly after `%` until an operator is tapped.
      return;
    }

    final nextText = _appendDigitToOperand(last.text, digit);
    if (nextText != null) {
      _tokens[_tokens.length - 1] = last.copyWith(text: nextText);
    }
  }

  /// Appends `'00'` cleanly without exceeding integer or decimal digit caps.
  void inputDoubleZero() {
    if (_isInitialValue) {
      _tokens
        ..clear()
        ..add(const _NumberToken('0'));
      _isInitialValue = false;
      return;
    }

    if (_tokens.isEmpty || _tokens.last is _OpToken) {
      if (_tokens.length >= maxCalculatorTokens) {
        return;
      }
      _tokens.add(const _NumberToken('0'));
      return;
    }

    final last = _tokens.last as _NumberToken;
    if (last.isPercent) {
      return;
    }

    // If current operand is simply "0", keep it as "0".
    if (last.text == '0') {
      return;
    }

    inputDigit('0');
    inputDigit('0');
  }

  /// Appends a decimal point `'.'` to the current operand.
  void inputDecimal() {
    if (_isInitialValue) {
      _tokens
        ..clear()
        ..add(const _NumberToken('0.'));
      _isInitialValue = false;
      return;
    }

    if (_tokens.isEmpty || _tokens.last is _OpToken) {
      if (_tokens.length >= maxCalculatorTokens) {
        return;
      }
      _tokens.add(const _NumberToken('0.'));
      return;
    }

    final last = _tokens.last as _NumberToken;
    if (last.isPercent || last.text.contains('.')) {
      return;
    }
    _tokens[_tokens.length - 1] = last.copyWith(text: '${last.text}.');
  }

  /// Appends or replaces a binary operator (`+`, `-`, `*`, `/`).
  void inputOperator(CalculatorOperator op) {
    _isInitialValue = false;
    if (_tokens.isEmpty) {
      // Allow starting from 0 when tapping an operator on an empty input.
      _tokens
        ..add(const _NumberToken('0'))
        ..add(_OpToken(op));
      return;
    }

    final last = _tokens.last;
    if (last is _OpToken) {
      _tokens[_tokens.length - 1] = _OpToken(op);
      return;
    }

    if (_tokens.length >= maxCalculatorTokens) {
      return;
    }

    // Trim trailing decimal point on the previous operand for clean display.
    if (last is _NumberToken && last.text.endsWith('.')) {
      final cleaned = last.text.substring(0, last.text.length - 1);
      _tokens[_tokens.length - 1] = last.copyWith(
        text: cleaned.isEmpty ? '0' : cleaned,
      );
    }

    _tokens.add(_OpToken(op));
  }

  /// Marks the trailing number operand as a percentage (e.g. `18%`).
  void inputPercent() {
    _isInitialValue = false;
    if (_tokens.isEmpty || _tokens.last is _OpToken) {
      return;
    }
    final last = _tokens.last as _NumberToken;
    if (last.isPercent) {
      return;
    }
    final cleaned = last.text.endsWith('.')
        ? last.text.substring(0, last.text.length - 1)
        : last.text;
    _tokens[_tokens.length - 1] = _NumberToken(
      cleaned.isEmpty ? '0' : cleaned,
      isPercent: true,
    );
  }

  /// Removes the last character or token.
  void backspace() {
    _isInitialValue = false;
    if (_tokens.isEmpty) {
      return;
    }
    final last = _tokens.last;
    if (last is _OpToken) {
      _tokens.removeLast();
      return;
    }
    final numToken = last as _NumberToken;
    if (numToken.isPercent) {
      _tokens[_tokens.length - 1] = numToken.copyWith(isPercent: false);
      return;
    }
    if (numToken.text.length <= 1) {
      _tokens.removeLast();
    } else {
      _tokens[_tokens.length - 1] = numToken.copyWith(
        text: numToken.text.substring(0, numToken.text.length - 1),
      );
    }
  }

  /// Clears the entire expression.
  void clearAll() {
    _tokens.clear();
    _isInitialValue = false;
  }

  /// Evaluates the current expression without modifying input state.
  ///
  /// Trailing binary operators are ignored during live preview so expressions
  /// like `120 +` preview `120.00` while composing.
  CalculatorEvaluation evaluate() {
    if (_tokens.isEmpty) {
      return const CalculatorEvaluation(
        paise: null,
        error: null,
        isEmpty: true,
        hasOperator: false,
      );
    }

    final hasOp = hasOperator;
    final evalTokens = List<_CalcToken>.from(_tokens);
    if (evalTokens.isNotEmpty && evalTokens.last is _OpToken) {
      evalTokens.removeLast();
    }

    if (evalTokens.isEmpty) {
      return const CalculatorEvaluation(
        paise: null,
        error: null,
        isEmpty: true,
        hasOperator: false,
      );
    }

    try {
      final result = _evaluateTokens(evalTokens);
      if (result.isNegative && !allowNegative) {
        return CalculatorEvaluation(
          paise: null,
          error: CalculatorError.negativeResult,
          isEmpty: false,
          hasOperator: hasOp,
        );
      }

      final roundedPaise = result.toRoundedPaise();
      final maxBig = BigInt.from(maxPaise);
      if (roundedPaise.abs() > maxBig) {
        return CalculatorEvaluation(
          paise: null,
          error: CalculatorError.exceedsLimit,
          isEmpty: false,
          hasOperator: hasOp,
        );
      }

      return CalculatorEvaluation(
        paise: roundedPaise.toInt(),
        error: null,
        isEmpty: false,
        hasOperator: hasOp,
      );
    } on _DivisionByZeroException {
      return CalculatorEvaluation(
        paise: null,
        error: CalculatorError.divisionByZero,
        isEmpty: false,
        hasOperator: hasOp,
      );
    } on FormatException {
      return CalculatorEvaluation(
        paise: null,
        error: CalculatorError.invalidExpression,
        isEmpty: false,
        hasOperator: hasOp,
      );
    }
  }

  /// Evaluates the expression and collapses it to its single formatted rupee
  /// result so the user can chain subsequent calculations.
  ///
  /// Returns the resulting [CalculatorEvaluation]. On error, keeps the current
  /// expression intact so the user can fix it.
  CalculatorEvaluation commitEquals() {
    final result = evaluate();
    if (!result.isValid) {
      return result;
    }
    _tokens
      ..clear()
      ..add(_NumberToken(_formatCompactRupees(result.paise!)));
    _isInitialValue = false;
    return result;
  }

  String? _appendDigitToOperand(String current, String digit) {
    final dotIndex = current.indexOf('.');
    if (dotIndex != -1) {
      final fracLen = current.length - dotIndex - 1;
      if (fracLen >= maxCalculatorDecimalDigits) {
        return null;
      }
      return '$current$digit';
    }

    final isNeg = current.startsWith('-');
    final digitsPart = isNeg ? current.substring(1) : current;
    if (digitsPart == '0') {
      return isNeg ? '-$digit' : digit;
    }
    if (digitsPart.length >= maxCalculatorIntegerDigits) {
      return null;
    }
    return '$current$digit';
  }

  _Rational _evaluateTokens(List<_CalcToken> tokens) {
    // Pass 1: resolve `*`, `/`, and standalone / multiplicative `%`.
    // Percent after `+` or `-` is deferred to Pass 2 so `500 + 18%` equals
    // `500 + (500 * 18 / 100) = 590`.
    final addSubValues =
        <({CalculatorOperator? op, _Rational value, bool isRelativePercent})>[];

    var index = 0;
    while (index < tokens.length) {
      CalculatorOperator? pendingAddSub;
      if (index > 0) {
        final opTok = tokens[index];
        if (opTok is! _OpToken || opTok.op.isHighPrecedence) {
          throw const FormatException('Expected additive operator');
        }
        pendingAddSub = opTok.op;
        index++;
      }

      if (index >= tokens.length || tokens[index] is! _NumberToken) {
        throw const FormatException('Expected number token');
      }

      final firstNumTok = tokens[index] as _NumberToken;
      index++;

      final hasMulDivFollowing =
          index < tokens.length &&
          tokens[index] is _OpToken &&
          (tokens[index] as _OpToken).op.isHighPrecedence;

      if (!hasMulDivFollowing &&
          pendingAddSub != null &&
          firstNumTok.isPercent) {
        // Standalone percent term after `+` or `-`: relative to running total.
        addSubValues.add((
          op: pendingAddSub,
          value: _parseTokenRational(firstNumTok.text) / _Rational.hundred,
          isRelativePercent: true,
        ));
        continue;
      }

      var termValue = _parseTokenRational(firstNumTok.text);
      if (firstNumTok.isPercent) {
        termValue = termValue / _Rational.hundred;
      }

      while (index < tokens.length &&
          tokens[index] is _OpToken &&
          (tokens[index] as _OpToken).op.isHighPrecedence) {
        final mulDivOp = (tokens[index] as _OpToken).op;
        index++;
        if (index >= tokens.length || tokens[index] is! _NumberToken) {
          throw const FormatException('Expected operand for multiplicative op');
        }
        final rightTok = tokens[index] as _NumberToken;
        index++;
        var rightVal = _parseTokenRational(rightTok.text);
        if (rightTok.isPercent) {
          rightVal = rightVal / _Rational.hundred;
        }
        termValue = mulDivOp == CalculatorOperator.multiply
            ? termValue * rightVal
            : termValue / rightVal;
      }

      addSubValues.add((
        op: pendingAddSub,
        value: termValue,
        isRelativePercent: false,
      ));
    }

    // Pass 2: fold `+` and `-` left-to-right, applying relative `%` to the
    // running left-hand total.
    var total = _Rational.zero;
    for (final entry in addSubValues) {
      if (entry.op == null) {
        total = entry.value;
      } else if (entry.op == CalculatorOperator.add) {
        final delta = entry.isRelativePercent
            ? total * entry.value
            : entry.value;
        total = total + delta;
      } else {
        final delta = entry.isRelativePercent
            ? total * entry.value
            : entry.value;
        total = total - delta;
      }
    }
    return total;
  }

  _Rational _parseTokenRational(String text) {
    var cleaned = text.trim();
    if (cleaned.isEmpty || cleaned == '.') {
      return _Rational.zero;
    }
    var isNeg = false;
    if (cleaned.startsWith('-')) {
      isNeg = true;
      cleaned = cleaned.substring(1);
    }
    if (cleaned.endsWith('.')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    if (cleaned.isEmpty) {
      return _Rational.zero;
    }

    final parts = cleaned.split('.');
    if (parts.length > 2) {
      throw const FormatException('Multiple decimal points');
    }

    final wholeStr = parts[0].isEmpty ? '0' : parts[0];
    final fracStr = parts.length == 2 ? parts[1] : '';
    final digitsStr = '$wholeStr$fracStr';
    final num = BigInt.tryParse(digitsStr);
    if (num == null) {
      throw const FormatException('Invalid numeric digits');
    }
    final den = BigInt.from(10).pow(fracStr.length);
    return _Rational(isNeg ? -num : num, den);
  }

  static String _formatCompactRupees(int paise) {
    final isNeg = paise < 0;
    final abs = paise.abs();
    final rupees = abs ~/ 100;
    final frac = abs % 100;
    if (frac == 0) {
      return isNeg ? '-$rupees' : '$rupees';
    }
    final fracStr = frac.toString().padLeft(2, '0');
    return isNeg ? '-$rupees.$fracStr' : '$rupees.$fracStr';
  }
}
