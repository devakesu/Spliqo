import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';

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

/// Floating frosted-glass bottom navigation dock featuring a gliding
/// tonal active pill and accessible inactive tab accents.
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

    final colors = AppSemanticColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final slideDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 260);
    final microDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 200);

    final safeIndex = currentIndex.clamp(0, items.length - 1);
    final activeItem = items[safeIndex];
    final activeTabColor = activeItem.activeColor ?? AppColors.brandPrimary;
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
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: AppRadius.roundedCrystal,
                boxShadow: isDark ? null : AppShadows.floatingSurface,
              ),
              child: ClipRRect(
                borderRadius: AppRadius.roundedCrystal,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [colors.glassStart, colors.glassEnd],
                      ),
                      borderRadius: AppRadius.roundedCrystal,
                      border: Border.all(color: colors.glassBorder, width: 1.2),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(_dockPadding),
                      child: Stack(
                        children: [
                          if (!hasPrimaryItem)
                            Positioned.fill(
                              child: IgnorePointer(
                                child: AnimatedAlign(
                                  alignment: Alignment(activeAlignmentX, 0),
                                  duration: slideDuration,
                                  curve: Curves.easeOutCubic,
                                  child: FractionallySizedBox(
                                    widthFactor: 1 / items.length,
                                    heightFactor: 1,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 2,
                                      ),
                                      child: _GlidingActivePill(
                                        gradient: activePillGradient,
                                        duration: slideDuration,
                                        radius: _innerPillRadius,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Row(
                            children: List.generate(items.length, (index) {
                              final item = items[index];
                              final isSelected = index == safeIndex;

                              if (item.isPrimary) {
                                return _buildPrimaryAction(item, () {
                                  unawaited(HapticFeedback.mediumImpact());
                                  onTap(index);
                                });
                              }

                              return Expanded(
                                child: _CrystalNavTab(
                                  item: item,
                                  isSelected: isSelected,
                                  isDark: isDark,
                                  showInlinePill: hasPrimaryItem,
                                  inlineGradient: _resolveActiveGradient(item),
                                  microDuration: microDuration,
                                  reduceMotion: reduceMotion,
                                  fallbackAccent: activeTabColor,
                                  onPressed: () {
                                    unawaited(HapticFeedback.selectionClick());
                                    onTap(index);
                                  },
                                ),
                              );
                            }),
                          ),
                        ],
                      ),
                    ),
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
    final baseColor = item.activeColor ?? AppColors.brandPrimary;
    final deeperColor =
        Color.lerp(baseColor, AppColors.black, 0.22) ?? baseColor;
    return LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [deeperColor, baseColor],
    );
  }

  Widget _buildPrimaryAction(CrystalNavItem item, VoidCallback onPressed) {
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
            gradient: AppGradients.primaryAction,
            borderRadius: AppRadius.roundedFull,
            boxShadow: AppShadows.softCard,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(
                child: Icon(item.activeIcon, size: 20, color: AppColors.white),
              ),
              const SizedBox(width: AppSpacing.xs),
              Text(
                item.label,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.white,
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
    required this.duration,
    required this.radius,
  });

  final Gradient gradient;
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
        boxShadow: AppShadows.softCard,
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
    required this.fallbackAccent,
    required this.onPressed,
  });

  final CrystalNavItem item;
  final bool isSelected;
  final bool isDark;
  final bool showInlinePill;
  final Gradient inlineGradient;
  final Duration microDuration;
  final bool reduceMotion;
  final Color fallbackAccent;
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
    final colors = AppSemanticColors.of(context);
    final accentColor = item.activeColor ?? widget.fallbackAccent;

    final inactiveIconColor = isDark
        ? (item.inactiveIconColorDark ?? colors.readableAccent(accentColor))
        : (item.inactiveIconColorLight ?? colors.readableAccent(accentColor));

    final inactiveLabelColor = colors.navInactiveLabel;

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
                    boxShadow: AppShadows.softCard,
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
                          : accentColor.withValues(alpha: isDark ? 0.16 : 0.10),
                      borderRadius: AppRadius.roundedFull,
                    ),
                    child: AnimatedScale(
                      scale: isSelected ? 1.1 : 1.0,
                      duration: widget.microDuration,
                      curve: Curves.easeOutBack,
                      child: Icon(
                        isSelected ? item.activeIcon : item.icon,
                        size: isSelected ? 22 : 20,
                        color: isSelected ? AppColors.white : inactiveIconColor,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppSpacing.xxs + 1),
                AnimatedDefaultTextStyle(
                  duration: widget.microDuration,
                  curve: Curves.easeOutCubic,
                  style: TextStyle(
                    fontFamily: Theme.of(context)
                        .textTheme
                        .labelMedium
                        ?.fontFamily,
                    fontSize: isSelected ? 11.5 : 11,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                    color: isSelected ? AppColors.white : inactiveLabelColor,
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
