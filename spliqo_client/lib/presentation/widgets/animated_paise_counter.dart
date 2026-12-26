import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/utils/currency_formatter.dart';

/// Smooth animated counter for running estimated or final share amounts in pure integer paise.
class AnimatedPaiseCounter extends StatelessWidget {
  const new({
    required this.amountPaise,
    this.style,
    this.duration = const Duration(milliseconds: 280),
    this.curve = Curves.easeOutCubic,
    super.key,
  });

  final int amountPaise;
  final TextStyle? style;
  final Duration duration;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    final disableAnimations =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final effectiveDuration = disableAnimations ? Duration.zero : duration;

    // MONEY: Pure integer paise animation via IntTween (no floats).
    return TweenAnimationBuilder<int>(
      key: const ValueKey('animated_paise_counter_tween'),
      tween: IntTween(end: amountPaise),
      duration: effectiveDuration,
      curve: curve,
      builder: (context, value, _) {
        return Text(CurrencyFormatter.formatPaise(value), style: style);
      },
    );
  }
}
