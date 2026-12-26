import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';

/// Decorative icon placement used in a category card's background wallpaper.
@immutable
class _BgIconSpec {
  const new({
    required this.icon,
    required this.alignment,
    required this.size,
    required this.angleRadians,
    required this.opacity,
  });

  final IconData icon;
  final Alignment alignment;
  final double size;
  final double angleRadians;
  final double opacity;
}

/// Visual definition for one split category selection tile.
@immutable
class _CategoryTileSpec {
  const new({
    required this.title,
    required this.heroIcon,
    required this.gradient,
    required this.scrimColor,
    required this.subtitleColor,
    required this.wallpaperIcons,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final IconData heroIcon;
  final LinearGradient gradient;
  final Color scrimColor;
  final Color subtitleColor;
  final List<_BgIconSpec> wallpaperIcons;
}

const List<_CategoryTileSpec> _kCategorySpecs = [
  _CategoryTileSpec(
    title: AppStrings.categoryFood,
    heroIcon: Icons.restaurant_rounded,
    gradient: AppGradients.categoryFood,
    scrimColor: AppColors.terracottaDeep,
    subtitleColor: AppColors.terracottaSoft,
    wallpaperIcons: [
      _BgIconSpec(
        icon: Icons.local_pizza_rounded,
        alignment: Alignment(0.88, -0.78),
        size: 38,
        angleRadians: -0.28,
        opacity: 0.17,
      ),
      _BgIconSpec(
        icon: Icons.lunch_dining_rounded,
        alignment: Alignment(0.22, -0.72),
        size: 26,
        angleRadians: 0.18,
        opacity: 0.14,
      ),
      _BgIconSpec(
        icon: Icons.local_cafe_rounded,
        alignment: Alignment(0.92, -0.05),
        size: 32,
        angleRadians: 0.24,
        opacity: 0.16,
      ),
      _BgIconSpec(
        icon: Icons.ramen_dining_rounded,
        alignment: Alignment(0.32, -0.10),
        size: 24,
        angleRadians: -0.16,
        opacity: 0.12,
      ),
      _BgIconSpec(
        icon: Icons.bakery_dining_rounded,
        alignment: Alignment(-0.84, 0.08),
        size: 24,
        angleRadians: -0.22,
        opacity: 0.12,
      ),
      _BgIconSpec(
        icon: Icons.icecream_rounded,
        alignment: Alignment(0.76, 0.66),
        size: 34,
        angleRadians: 0.22,
        opacity: 0.15,
      ),
      _BgIconSpec(
        icon: Icons.fastfood_rounded,
        alignment: Alignment(0.08, 0.44),
        size: 22,
        angleRadians: -0.14,
        opacity: 0.10,
      ),
    ],
  ),
  _CategoryTileSpec(
    title: AppStrings.categoryTravel,
    heroIcon: Icons.flight_takeoff_rounded,
    gradient: AppGradients.categoryTravel,
    scrimColor: AppColors.oceanBlueDeep,
    subtitleColor: AppColors.oceanBlueSoft,
    wallpaperIcons: [
      _BgIconSpec(
        icon: Icons.flight_rounded,
        alignment: Alignment(0.84, -0.78),
        size: 38,
        angleRadians: 0.36,
        opacity: 0.17,
      ),
      _BgIconSpec(
        icon: Icons.directions_car_rounded,
        alignment: Alignment(0.24, -0.70),
        size: 25,
        angleRadians: -0.14,
        opacity: 0.13,
      ),
      _BgIconSpec(
        icon: Icons.luggage_rounded,
        alignment: Alignment(0.92, -0.02),
        size: 34,
        angleRadians: -0.18,
        opacity: 0.16,
      ),
      _BgIconSpec(
        icon: Icons.train_rounded,
        alignment: Alignment(0.30, -0.08),
        size: 24,
        angleRadians: 0.14,
        opacity: 0.12,
      ),
      _BgIconSpec(
        icon: Icons.map_rounded,
        alignment: Alignment(-0.82, 0.10),
        size: 25,
        angleRadians: 0.20,
        opacity: 0.12,
      ),
      _BgIconSpec(
        icon: Icons.hotel_rounded,
        alignment: Alignment(0.74, 0.68),
        size: 32,
        angleRadians: -0.12,
        opacity: 0.15,
      ),
      _BgIconSpec(
        icon: Icons.beach_access_rounded,
        alignment: Alignment(0.14, 0.42),
        size: 23,
        angleRadians: 0.24,
        opacity: 0.10,
      ),
    ],
  ),
  _CategoryTileSpec(
    title: AppStrings.categorySubscriptions,
    subtitle: AppStrings.categorySubscriptionsSubtitle,
    heroIcon: Icons.autorenew_rounded,
    gradient: AppGradients.categorySubscriptions,
    scrimColor: AppColors.brandPrimaryDeep,
    subtitleColor: AppColors.brandPrimarySoft,
    wallpaperIcons: [
      _BgIconSpec(
        icon: Icons.live_tv_rounded,
        alignment: Alignment(0.86, -0.76),
        size: 36,
        angleRadians: -0.18,
        opacity: 0.17,
      ),
      _BgIconSpec(
        icon: Icons.wifi_rounded,
        alignment: Alignment(0.22, -0.74),
        size: 26,
        angleRadians: 0.22,
        opacity: 0.14,
      ),
      _BgIconSpec(
        icon: Icons.home_rounded,
        alignment: Alignment(0.92, -0.06),
        size: 34,
        angleRadians: 0.14,
        opacity: 0.16,
      ),
      _BgIconSpec(
        icon: Icons.bolt_rounded,
        alignment: Alignment(0.32, -0.16),
        size: 24,
        angleRadians: -0.20,
        opacity: 0.13,
      ),
      _BgIconSpec(
        icon: Icons.music_note_rounded,
        alignment: Alignment(-0.84, 0.04),
        size: 24,
        angleRadians: 0.18,
        opacity: 0.12,
      ),
      _BgIconSpec(
        icon: Icons.water_drop_rounded,
        alignment: Alignment(0.80, 0.56),
        size: 28,
        angleRadians: -0.24,
        opacity: 0.13,
      ),
      _BgIconSpec(
        icon: Icons.cloud_rounded,
        alignment: Alignment(0.08, -0.34),
        size: 22,
        angleRadians: 0.12,
        opacity: 0.11,
      ),
    ],
  ),
  _CategoryTileSpec(
    title: AppStrings.categoryOthers,
    subtitle: AppStrings.categoryOthersSubtitle,
    heroIcon: Icons.grid_view_rounded,
    gradient: AppGradients.categoryOthers,
    scrimColor: AppColors.berryDeep,
    subtitleColor: AppColors.berrySoft,
    wallpaperIcons: [
      _BgIconSpec(
        icon: Icons.confirmation_number_rounded,
        alignment: Alignment(0.88, -0.74),
        size: 38,
        angleRadians: -0.28,
        opacity: 0.17,
      ),
      _BgIconSpec(
        icon: Icons.celebration_rounded,
        alignment: Alignment(0.24, -0.72),
        size: 26,
        angleRadians: 0.16,
        opacity: 0.14,
      ),
      _BgIconSpec(
        icon: Icons.local_gas_station_rounded,
        alignment: Alignment(0.92, -0.02),
        size: 32,
        angleRadians: 0.18,
        opacity: 0.16,
      ),
      _BgIconSpec(
        icon: Icons.local_movies_rounded,
        alignment: Alignment(0.30, -0.14),
        size: 24,
        angleRadians: -0.22,
        opacity: 0.12,
      ),
      _BgIconSpec(
        icon: Icons.shopping_bag_rounded,
        alignment: Alignment(-0.84, 0.04),
        size: 24,
        angleRadians: -0.16,
        opacity: 0.12,
      ),
      _BgIconSpec(
        icon: Icons.sports_esports_rounded,
        alignment: Alignment(0.80, 0.58),
        size: 30,
        angleRadians: 0.22,
        opacity: 0.14,
      ),
      _BgIconSpec(
        icon: Icons.card_giftcard_rounded,
        alignment: Alignment(0.08, -0.32),
        size: 22,
        angleRadians: -0.14,
        opacity: 0.11,
      ),
    ],
  ),
];

/// Responsive 2x2 grid of colorful split category selection tiles.
///
/// Uses [IntrinsicHeight] rows with width-derived minimum heights (3/4 of
/// tile width) so tiles stay compact landscape cards at default text scale
/// and expand gracefully without clipping or overflowing under large text.
class SplitCategoryGrid extends StatelessWidget {
  const new({
    this.onFoodTap,
    this.onTravelTap,
    this.onSubscriptionsTap,
    this.onOthersTap,
    super.key,
  });

  final VoidCallback? onFoodTap;
  final VoidCallback? onTravelTap;
  final VoidCallback? onSubscriptionsTap;
  final VoidCallback? onOthersTap;

  static const double _gap = AppSpacing.sm + 4;
  static const double _heightRatio = 0.60;
  static const double _minCardHeight = 96;
  static const double _maxCardHeight = 124;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rawTileWidth = (constraints.maxWidth - _gap) / 2;
        final cardMinHeight = (rawTileWidth * _heightRatio).clamp(
          _minCardHeight,
          _maxCardHeight,
        );

        return Column(
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _CategoryTile(
                      spec: _kCategorySpecs[0],
                      minHeight: cardMinHeight,
                      onTap: onFoodTap,
                    ),
                  ),
                  const SizedBox(width: _gap),
                  Expanded(
                    child: _CategoryTile(
                      spec: _kCategorySpecs[1],
                      minHeight: cardMinHeight,
                      onTap: onTravelTap,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: _gap),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: _CategoryTile(
                      spec: _kCategorySpecs[2],
                      minHeight: cardMinHeight,
                      onTap: onSubscriptionsTap,
                    ),
                  ),
                  const SizedBox(width: _gap),
                  Expanded(
                    child: _CategoryTile(
                      spec: _kCategorySpecs[3],
                      minHeight: cardMinHeight,
                      onTap: onOthersTap,
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

class _CategoryTile extends StatelessWidget {
  const new({required this.spec, required this.minHeight, this.onTap});

  final _CategoryTileSpec spec;
  final double minHeight;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final semanticLabel = spec.subtitle == null
        ? spec.title
        : '${spec.title}, ${spec.subtitle}';

    return Semantics(
      button: true,
      label: semanticLabel,
      excludeSemantics: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: AppRadius.roundedLg,
          boxShadow: isDark ? null : AppShadows.softCard,
        ),
        child: ClipRRect(
          borderRadius: AppRadius.roundedLg,
          child: Material(
            color: Colors.transparent,
            child: Ink(
              decoration: BoxDecoration(
                gradient: spec.gradient,
                borderRadius: AppRadius.roundedLg,
                border: Border.all(
                  color: AppColors.white.withValues(
                    alpha: isDark ? 0.16 : 0.22,
                  ),
                ),
              ),
              child: InkWell(
                onTap: onTap ?? () {},
                borderRadius: AppRadius.roundedLg,
                splashColor: AppColors.white.withValues(alpha: 0.18),
                highlightColor: AppColors.white.withValues(alpha: 0.08),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: minHeight),
                  child: Stack(
                    children: [
                      // Decorative category-related icon wallpaper.
                      Positioned.fill(
                        child: ExcludeSemantics(
                          child: _CategoryIconWallpaper(
                            icons: spec.wallpaperIcons,
                            scrimColor: spec.scrimColor,
                          ),
                        ),
                      ),

                      // Foreground content.
                      Padding(
                        padding: const EdgeInsets.all(AppSpacing.md),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: AppColors.white.withValues(alpha: 0.18),
                                borderRadius: AppRadius.roundedSm,
                                border: Border.all(
                                  color: AppColors.white.withValues(
                                    alpha: 0.24,
                                  ),
                                ),
                              ),
                              child: Icon(
                                spec.heroIcon,
                                color: AppColors.white,
                                size: 16,
                              ),
                            ),
                            const SizedBox(height: AppSpacing.sm + 2),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  spec.title,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: AppColors.white,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.2,
                                    height: 1.15,
                                  ),
                                ),
                                if (spec.subtitle != null) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    spec.subtitle!,
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: spec.subtitleColor,
                                      fontWeight: FontWeight.w500,
                                      letterSpacing: 0.05,
                                      height: 1.2,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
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
}

class _CategoryIconWallpaper extends StatelessWidget {
  const new({required this.icons, required this.scrimColor});

  final List<_BgIconSpec> icons;
  final Color scrimColor;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        for (final item in icons)
          Align(
            alignment: item.alignment,
            child: Transform.rotate(
              angle: item.angleRadians,
              child: Icon(
                item.icon,
                size: item.size,
                color: AppColors.white.withValues(alpha: item.opacity),
              ),
            ),
          ),
        // Gentle same-hue bottom scrim keeps titles & subtitles razor sharp.
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                scrimColor.withValues(alpha: 0),
                scrimColor.withValues(alpha: 0.24),
              ],
            ),
          ),
          child: const SizedBox.expand(),
        ),
      ],
    );
  }
}
