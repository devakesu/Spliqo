import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';

/// Navigation item model for [CrystalNavBar].
class CrystalNavItem {
  const new({
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.activeColor,
    this.activeGradient,
    this.inactiveIconColorLight,
    this.inactiveIconColorDark,
    this.isPrimary = false,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final Color? activeColor;
  final Gradient? activeGradient;
  final Color? inactiveIconColorLight;
  final Color? inactiveIconColorDark;
  final bool isPrimary;
}

/// Floating chromatic frosted-glass bottom navigation dock featuring a
/// continuous gliding jewel-gradient active pill, pastel-tinted inactive icon
/// accents, and an iridescent prism rim.
class CrystalNavBar extends StatelessWidget {
  const new({
    required this.currentIndex,
    required this.onTap,
    required this.items,
    super.key,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<CrystalNavItem> items;

  static const double _dockPadding = 6;
  static const double _maxDockWidth = 420;
  static const double _innerPillRadius = AppRadius.crystal - _dockPadding;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const SizedBox.shrink();
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final slideDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 300);
    final microDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);

    final safeIndex = currentIndex.clamp(0, items.length - 1);
    final activeItem = items[safeIndex];
    final activeTabColor = activeItem.activeColor ?? AppColors.radiantViolet;
    final activePillGradient = _resolveActiveGradient(activeItem);
    final hasPrimaryItem = items.any((item) => item.isPrimary);

    final activeAlignmentX = items.length > 1
        ? -1.0 + (2.0 * safeIndex / (items.length - 1))
        : 0.0;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md + 4,
          AppSpacing.xs,
          AppSpacing.md + 4,
          AppSpacing.sm + 2,
        ),
        child: Center(
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxDockWidth),
            child: AnimatedContainer(
              duration: slideDuration,
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: AppRadius.roundedCrystal,
                boxShadow: [
                  BoxShadow(
                    color: activeTabColor.withValues(
                      alpha: isDark ? 0.34 : 0.24,
                    ),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                  BoxShadow(
                    color: (isDark ? Colors.black : AppColors.textPrimaryLight)
                        .withValues(alpha: isDark ? 0.45 : 0.10),
                    blurRadius: 14,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: AppRadius.roundedCrystal,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                  child: Stack(
                    children: [
                      // Chromatic frosted-glass dock shell
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: isDark
                                ? const [
                                    AppColors.liquidGlassDarkStart,
                                    AppColors.liquidGlassDarkMid,
                                    AppColors.liquidGlassDarkEnd,
                                  ]
                                : const [
                                    AppColors.liquidGlassLightStart,
                                    AppColors.liquidGlassLightMid,
                                    AppColors.liquidGlassLightEnd,
                                  ],
                          ),
                          borderRadius: AppRadius.roundedCrystal,
                        ),
                        child: Stack(
                          children: [
                            // Gliding ambient aurora spotlight behind active slot
                            Positioned.fill(
                              child: IgnorePointer(
                                child: AnimatedContainer(
                                  duration: slideDuration,
                                  curve: Curves.easeOutCubic,
                                  decoration: BoxDecoration(
                                    borderRadius: AppRadius.roundedCrystal,
                                    gradient: RadialGradient(
                                      center: Alignment(
                                        activeAlignmentX * 0.72,
                                        0,
                                      ),
                                      radius: 1.15,
                                      colors: [
                                        activeTabColor.withValues(
                                          alpha: isDark ? 0.30 : 0.22,
                                        ),
                                        activeTabColor.withValues(
                                          alpha: isDark ? 0.10 : 0.06,
                                        ),
                                        Colors.transparent,
                                      ],
                                      stops: const [0.0, 0.55, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Subtle top-edge glass sheen
                            Positioned(
                              top: 0,
                              left: 18,
                              right: 18,
                              height: 16,
                              child: IgnorePointer(
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: const BorderRadius.vertical(
                                      top: Radius.circular(AppRadius.crystal),
                                    ),
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        Colors.white.withValues(
                                          alpha: isDark ? 0.14 : 0.65,
                                        ),
                                        Colors.white.withValues(alpha: 0),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Gliding active jewel pill + interactive tab slots
                            Padding(
                              padding: const EdgeInsets.all(_dockPadding),
                              child: Stack(
                                children: [
                                  if (!hasPrimaryItem)
                                    Positioned.fill(
                                      child: IgnorePointer(
                                        child: AnimatedAlign(
                                          alignment: Alignment(
                                            activeAlignmentX,
                                            0,
                                          ),
                                          duration: slideDuration,
                                          curve: Curves.easeOutCubic,
                                          child: FractionallySizedBox(
                                            widthFactor: 1 / items.length,
                                            heightFactor: 1,
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 2,
                                                  ),
                                              child: _GlidingActivePill(
                                                gradient: activePillGradient,
                                                accentColor: activeTabColor,
                                                isDark: isDark,
                                                duration: slideDuration,
                                                radius: _innerPillRadius,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  Row(
                                    children: List.generate(
                                      items.length,
                                      (index) {
                                        final item = items[index];
                                        final isSelected = index == safeIndex;

                                        if (item.isPrimary) {
                                          return _buildPrimaryAction(
                                            item,
                                            () {
                                              unawaited(
                                                HapticFeedback.mediumImpact(),
                                              );
                                              onTap(index);
                                            },
                                          );
                                        }

                                        return Expanded(
                                          child: _CrystalNavTab(
                                            item: item,
                                            isSelected: isSelected,
                                            isDark: isDark,
                                            showInlinePill: hasPrimaryItem,
                                            inlineGradient:
                                                _resolveActiveGradient(item),
                                            microDuration: microDuration,
                                            reduceMotion: reduceMotion,
                                            onPressed: () {
                                              unawaited(
                                                HapticFeedback.selectionClick(),
                                              );
                                              onTap(index);
                                            },
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Prismatic iridescent rim highlight
                      Positioned.fill(
                        child: IgnorePointer(
                          child: CustomPaint(
                            painter: _PrismDockRimPainter(
                              radius: AppRadius.crystal,
                              isDark: isDark,
                              accentColor: activeTabColor,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Gradient _resolveActiveGradient(CrystalNavItem item) {
    if (item.activeGradient != null) {
      return item.activeGradient!;
    }
    final baseColor = item.activeColor ?? AppColors.radiantViolet;
    final deeperColor =
        Color.lerp(baseColor, Colors.black, 0.22) ?? baseColor;
    final richerAccent =
        Color.lerp(baseColor, AppColors.radiantViolet, 0.25) ?? baseColor;
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [deeperColor, baseColor, richerAccent],
    );
  }

  Widget _buildPrimaryAction(
    CrystalNavItem item,
    VoidCallback onPressed,
  ) {
    return Semantics(
      button: true,
      label: item.label,
      onTap: onPressed,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onPressed,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.md + 2,
            vertical: AppSpacing.sm + 2,
          ),
          decoration: const BoxDecoration(
            gradient: AppGradients.primaryRadiance,
            borderRadius: AppRadius.roundedFull,
            boxShadow: AppShadows.primaryGlow,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(
                  item.activeIcon,
                  size: 20,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                item.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: 0.2,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlidingActivePill extends StatelessWidget {
  const new({
    required this.gradient,
    required this.accentColor,
    required this.isDark,
    required this.duration,
    required this.radius,
  });

  final Gradient gradient;
  final Color accentColor;
  final bool isDark;
  final Duration duration;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final pillBorderRadius = BorderRadius.all(Radius.circular(radius));

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: pillBorderRadius,
        border: Border.all(
          color: Colors.white.withValues(alpha: isDark ? 0.28 : 0.45),
        ),
        boxShadow: [
          BoxShadow(
            color: accentColor.withValues(alpha: isDark ? 0.46 : 0.34),
            blurRadius: 14,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: pillBorderRadius,
        child: Align(
          alignment: Alignment.topCenter,
          child: Container(
            height: 22,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.white.withValues(alpha: isDark ? 0.22 : 0.30),
                  Colors.white.withValues(alpha: isDark ? 0.05 : 0.08),
                  Colors.white.withValues(alpha: 0),
                ],
                stops: const [0.0, 0.45, 1.0],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CrystalNavTab extends StatefulWidget {
  const new({
    required this.item,
    required this.isSelected,
    required this.isDark,
    required this.showInlinePill,
    required this.inlineGradient,
    required this.microDuration,
    required this.reduceMotion,
    required this.onPressed,
  });

  final CrystalNavItem item;
  final bool isSelected;
  final bool isDark;
  final bool showInlinePill;
  final Gradient inlineGradient;
  final Duration microDuration;
  final bool reduceMotion;
  final VoidCallback onPressed;

  @override
  State<_CrystalNavTab> createState() => _CrystalNavTabState();
}

class _CrystalNavTabState extends State<_CrystalNavTab> {
  bool _isPressed = false;

  void _setPressed(bool value) {
    if (_isPressed == value) {
      return;
    }
    setState(() {
      _isPressed = value;
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final isSelected = widget.isSelected;
    final isDark = widget.isDark;
    final accentColor = item.activeColor ?? AppColors.radiantViolet;

    final inactiveIconColor = isDark
        ? (item.inactiveIconColorDark ??
              Color.lerp(accentColor, Colors.white, 0.45) ??
              accentColor)
        : (item.inactiveIconColorLight ??
              Color.lerp(accentColor, Colors.black, 0.22) ??
              accentColor);

    final inactiveLabelColor = isDark
        ? AppColors.navInactiveLabelDark
        : AppColors.navInactiveLabelLight;

    final pressDuration = widget.reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 90);

    return Semantics(
      button: true,
      selected: isSelected,
      label: item.label,
      onTap: widget.onPressed,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: widget.onPressed,
        onTapDown: (_) => _setPressed(true),
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        behavior: HitTestBehavior.opaque,
        child: AnimatedScale(
          scale: _isPressed && !widget.reduceMotion ? 0.93 : 1.0,
          duration: pressDuration,
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: widget.microDuration,
            curve: Curves.easeOutCubic,
            constraints: const BoxConstraints(minHeight: 56),
            margin: const EdgeInsets.symmetric(horizontal: 2),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs + 2,
              vertical: AppSpacing.sm - 1,
            ),
            decoration: widget.showInlinePill && isSelected
                ? BoxDecoration(
                    gradient: widget.inlineGradient,
                    borderRadius: const BorderRadius.all(
                      Radius.circular(CrystalNavBar._innerPillRadius),
                    ),
                    border: Border.all(
                      color: Colors.white.withValues(
                        alpha: isDark ? 0.28 : 0.45,
                      ),
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: accentColor.withValues(
                          alpha: isDark ? 0.44 : 0.34,
                        ),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  )
                : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ExcludeSemantics(
                  child: AnimatedContainer(
                    duration: widget.microDuration,
                    curve: Curves.easeOutCubic,
                    padding: EdgeInsets.symmetric(
                      horizontal: isSelected ? 6 : 11,
                      vertical: isSelected ? 2 : 3,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? Colors.transparent
                          : accentColor.withValues(
                              alpha: isDark ? 0.18 : 0.12,
                            ),
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: AnimatedScale(
                      scale: isSelected ? 1.1 : 1.0,
                      duration: widget.microDuration,
                      curve: Curves.easeOutBack,
                      child: Icon(
                        isSelected ? item.activeIcon : item.icon,
                        size: isSelected ? 22 : 20,
                        color: isSelected ? Colors.white : inactiveIconColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs + 1),
                AnimatedDefaultTextStyle(
                  duration: widget.microDuration,
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontFamily: Theme.of(context).textTheme.labelMedium?.fontFamily,
                    fontSize: isSelected ? 11.5 : 11,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                    color: isSelected ? Colors.white : inactiveLabelColor,
                    letterSpacing: isSelected ? 0.15 : 0.05,
                    height: 1.15,
                  ),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PrismDockRimPainter extends CustomPainter {
  const new({
    required this.radius,
    required this.isDark,
    required this.accentColor,
  });

  final double radius;
  final bool isDark;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(0.75),
      Radius.circular(radius),
    );

    final rimPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          AppColors.radiantVioletLight.withValues(alpha: isDark ? 0.55 : 0.55),
          AppColors.electricSkyLight.withValues(alpha: isDark ? 0.48 : 0.50),
          accentColor.withValues(alpha: isDark ? 0.62 : 0.55),
          AppColors.bubblegumPinkLight.withValues(alpha: isDark ? 0.55 : 0.52),
          AppColors.mintFreshLight.withValues(alpha: isDark ? 0.45 : 0.45),
        ],
        stops: const [0.0, 0.25, 0.5, 0.78, 1.0],
      ).createShader(rect);

    canvas.drawRRect(rrect, rimPaint);

    // Crisp specular top-edge catchlight
    final highlightPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: isDark ? 0.34 : 0.85),
          Colors.white.withValues(alpha: 0),
        ],
        stops: const [0.0, 0.42],
      ).createShader(rect);

    canvas.drawRRect(rrect, highlightPaint);
  }

  @override
  bool shouldRepaint(_PrismDockRimPainter oldDelegate) {
    return oldDelegate.isDark != isDark ||
        oldDelegate.accentColor != accentColor ||
        oldDelegate.radius != radius;
  }
}
