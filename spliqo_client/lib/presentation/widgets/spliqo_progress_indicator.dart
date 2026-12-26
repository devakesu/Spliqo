import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';

/// Modern animated circular progress indicator crafted for Spliqo.
///
/// Features a soft luminous track ring, a smoothly breathing comet arc with
/// a sweep alpha gradient and crisp leading tip dot, and (at sizes >= 34) a
/// delicate counter-rotating inner orbital arc with a gentle center pulse.
///
/// Respects `MediaQuery.disableAnimationsOf(context)` by rendering a clean
/// static 65% arc with no active ticker.
class SpliqoProgressIndicator extends StatefulWidget {
  const new({
    this.size = 32,
    this.strokeWidth,
    this.color,
    this.secondaryColor,
    this.trackColor,
    this.semanticLabel,
    super.key,
  });

  const new compact({
    this.size = 20,
    this.strokeWidth = 2.2,
    this.color,
    this.secondaryColor,
    this.trackColor,
    this.semanticLabel,
    super.key,
  });

  const new large({
    this.size = 48,
    this.strokeWidth = 3.6,
    this.color,
    this.secondaryColor,
    this.trackColor,
    this.semanticLabel,
    super.key,
  });

  final double size;
  final double? strokeWidth;
  final Color? color;
  final Color? secondaryColor;
  final Color? trackColor;
  final String? semanticLabel;

  @override
  State<SpliqoProgressIndicator> createState() =>
      _SpliqoProgressIndicatorState();
}

class _SpliqoProgressIndicatorState extends State<SpliqoProgressIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1250),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    if (disableAnimations) {
      _controller
        ..stop()
        ..value = 0.65;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = widget.color ?? colors.primaryFg;
    final resolvedSecondary =
        widget.secondaryColor ??
        (widget.color != null
            ? widget.color!.withValues(alpha: 0.72)
            : (isDark ? AppColors.tealInkDark : AppColors.tealLight));
    final resolvedTrack =
        widget.trackColor ?? primaryColor.withValues(alpha: 0.16);
    final resolvedStroke =
        widget.strokeWidth ?? (widget.size * 0.088).clamp(2.0, 4.0);
    final showOrbital = widget.size >= 34;

    return Semantics(
      label: widget.semanticLabel ?? 'Loading',
      child: RepaintBoundary(
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              return CustomPaint(
                painter: _SpliqoOrbitPainter(
                  progress: _controller.value,
                  primaryColor: primaryColor,
                  secondaryColor: resolvedSecondary,
                  trackColor: resolvedTrack,
                  strokeWidth: resolvedStroke,
                  showOrbital: showOrbital,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SpliqoOrbitPainter extends CustomPainter {
  const new({
    required this.progress,
    required this.primaryColor,
    required this.secondaryColor,
    required this.trackColor,
    required this.strokeWidth,
    required this.showOrbital,
  });

  final double progress;
  final Color primaryColor;
  final Color secondaryColor;
  final Color trackColor;
  final double strokeWidth;
  final bool showOrbital;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = (math.min(size.width, size.height) - strokeWidth) / 2;
    if (outerRadius <= 0) {
      return;
    }

    // 1. Luminous base track ring.
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = trackColor;
    canvas.drawCircle(center, outerRadius, trackPaint);

    // 2. Breathing outer comet arc with smooth sweep alpha gradient.
    const twoPi = math.pi * 2;
    final breath = 0.5 + 0.5 * math.sin(progress * twoPi - math.pi / 2);
    final sweep = (0.24 + 0.44 * breath) * twoPi;
    final startAngle = progress * twoPi - math.pi / 2;
    final outerRect = Rect.fromCircle(center: center, radius: outerRadius);

    const sweepStops = <double>[0, 0.35, 0.78, 1];
    final sweepColors = <Color>[
      primaryColor.withValues(alpha: 0),
      primaryColor.withValues(alpha: 0.32),
      primaryColor.withValues(alpha: 0.85),
      primaryColor,
    ];

    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: sweep,
        colors: sweepColors,
        stops: sweepStops,
        transform: GradientRotation(startAngle),
      ).createShader(outerRect);

    canvas.drawArc(outerRect, startAngle, sweep, false, arcPaint);

    // 3. Crisp specular tip dot leading the comet arc.
    final tipAngle = startAngle + sweep;
    final tipOffset = Offset(
      center.dx + outerRadius * math.cos(tipAngle),
      center.dy + outerRadius * math.sin(tipAngle),
    );
    final tipPaint = Paint()
      ..style = PaintingStyle.fill
      ..color = primaryColor;
    canvas.drawCircle(tipOffset, strokeWidth * 0.52, tipPaint);

    // 4. Dual-orbital detail for larger full-page / sheet loaders.
    if (showOrbital) {
      final innerRadius = outerRadius * 0.62;
      final innerStroke = (strokeWidth * 0.65).clamp(1.5, 3.0);
      final innerRect = Rect.fromCircle(center: center, radius: innerRadius);
      final innerStart = -progress * twoPi + math.pi * 0.35;
      final innerSweep = (0.30 + 0.22 * (1 - breath)) * twoPi;

      final innerTrackPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = innerStroke * 0.8
        ..color = secondaryColor.withValues(alpha: 0.14);
      canvas.drawCircle(center, innerRadius, innerTrackPaint);

      final innerArcPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = innerStroke
        ..strokeCap = StrokeCap.round
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: innerSweep,
          colors: [
            secondaryColor.withValues(alpha: 0),
            secondaryColor.withValues(alpha: 0.35),
            secondaryColor.withValues(alpha: 0.72),
          ],
          stops: const [0, 0.5, 1],
          transform: GradientRotation(innerStart),
        ).createShader(innerRect);
      canvas.drawArc(innerRect, innerStart, innerSweep, false, innerArcPaint);

      // Gentle breathing center dot.
      final dotRadius = outerRadius * (0.12 + 0.05 * breath);
      final dotPaint = Paint()
        ..style = PaintingStyle.fill
        ..color = primaryColor.withValues(alpha: 0.28 + 0.22 * breath);
      canvas.drawCircle(center, dotRadius, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SpliqoOrbitPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.secondaryColor != secondaryColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.strokeWidth != strokeWidth ||
        oldDelegate.showOrbital != showOrbital;
  }
}

/// Centered full-screen or pane loading lockup with a soft rounded medallion
/// surrounding [SpliqoProgressIndicator.large] and optional label copy.
class SpliqoLoadingState extends StatelessWidget {
  const new({this.label, this.subtitle, this.size = 52, super.key});

  final String? label;
  final String? subtitle;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.primarySoftBg,
                borderRadius: AppRadius.roundedXl,
                border: Border.all(color: colors.primaryBorder, width: 1.2),
                boxShadow: isDark ? null : AppShadows.softCard,
              ),
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.md + 2),
                child: SpliqoProgressIndicator.large(
                  size: size,
                  semanticLabel: label ?? 'Loading',
                ),
              ),
            ),
            if (label != null) ...[
              const SizedBox(height: AppSpacing.md),
              Text(
                label!,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                  color: colors.textPrimary,
                ),
              ),
            ],
            if (subtitle != null) ...[
              const SizedBox(height: AppSpacing.xs),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Text(
                  subtitle!,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Modern rounded capsule linear progress bar supporting both smooth animated
/// determinate progress and gliding gradient shimmer indeterminate activity.
class SpliqoLinearProgress extends StatefulWidget {
  const new({
    this.value,
    this.height = 6,
    this.color,
    this.gradient,
    this.trackColor,
    this.semanticLabel,
    super.key,
  });

  /// Fraction from 0.0 to 1.0. When null, renders an indeterminate shimmer bar.
  final double? value;
  final double height;
  final Color? color;
  final Gradient? gradient;
  final Color? trackColor;
  final String? semanticLabel;

  @override
  State<SpliqoLinearProgress> createState() => _SpliqoLinearProgressState();
}

class _SpliqoLinearProgressState extends State<SpliqoLinearProgress>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant SpliqoLinearProgress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.value == null) != (widget.value == null)) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final isIndeterminate = widget.value == null;
    if (!isIndeterminate) {
      _controller.stop();
      return;
    }
    if (disableAnimations) {
      _controller
        ..stop()
        ..value = 0.65;
    } else if (!_controller.isAnimating) {
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Gradient _resolveGradient(Color baseColor) {
    if (widget.gradient != null) {
      return widget.gradient!;
    }
    final lighter = Color.lerp(baseColor, AppColors.white, 0.22) ?? baseColor;
    return LinearGradient(colors: [baseColor, lighter]);
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppSemanticColors.of(context);
    final disableAnimations = MediaQuery.disableAnimationsOf(context);
    final baseColor = widget.color ?? colors.primaryFg;
    final resolvedTrack = widget.trackColor ?? colors.surfaceVariant;
    final fillGradient = _resolveGradient(baseColor);

    if (widget.value != null) {
      final target = widget.value!.clamp(0.0, 1.0);
      return Semantics(
        label: widget.semanticLabel ?? 'Progress ${(target * 100).round()}%',
        value: '${(target * 100).round()}%',
        child: ClipRRect(
          borderRadius: AppRadius.roundedFull,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: resolvedTrack,
              borderRadius: AppRadius.roundedFull,
            ),
            child: SizedBox(
              height: widget.height,
              width: double.infinity,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: target),
                duration: disableAnimations
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                curve: Curves.easeOutCubic,
                builder: (context, animatedValue, _) {
                  final clamped = animatedValue.clamp(0.0, 1.0);
                  if (clamped <= 0) {
                    return const SizedBox.shrink();
                  }
                  return Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(
                      widthFactor: clamped,
                      heightFactor: 1,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: fillGradient,
                          borderRadius: AppRadius.roundedFull,
                        ),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Container(
                            height: (widget.height * 0.34).clamp(1.0, 2.5),
                            decoration: BoxDecoration(
                              color: AppColors.white.withValues(alpha: 0.28),
                              borderRadius: AppRadius.roundedFull,
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      label: widget.semanticLabel ?? 'Loading',
      child: RepaintBoundary(
        child: ClipRRect(
          borderRadius: AppRadius.roundedFull,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: resolvedTrack,
              borderRadius: AppRadius.roundedFull,
            ),
            child: SizedBox(
              height: widget.height,
              width: double.infinity,
              child: disableAnimations
                  ? Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: 0.65,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: fillGradient,
                            borderRadius: AppRadius.roundedFull,
                          ),
                        ),
                      ),
                    )
                  : AnimatedBuilder(
                      animation: _controller,
                      builder: (context, _) {
                        final t = _controller.value;
                        final alignmentX = -1.8 + (t * 3.6);
                        return LayoutBuilder(
                          builder: (context, constraints) {
                            final pillWidth = constraints.maxWidth.isFinite
                                ? (constraints.maxWidth * 0.42).clamp(
                                    32.0,
                                    180.0,
                                  )
                                : 96.0;
                            return Align(
                              alignment: Alignment(alignmentX, 0),
                              child: SizedBox(
                                width: pillWidth,
                                height: widget.height,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        baseColor.withValues(alpha: 0.15),
                                        baseColor,
                                        Color.lerp(
                                              baseColor,
                                              AppColors.white,
                                              0.28,
                                            ) ??
                                            baseColor,
                                        baseColor.withValues(alpha: 0.15),
                                      ],
                                    ),
                                    borderRadius: AppRadius.roundedFull,
                                  ),
                                ),
                              ),
                            );
                          },
                        );
                      },
                    ),
            ),
          ),
        ),
      ),
    );
  }
}
