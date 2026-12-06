import 'package:flutter/material.dart';
import 'package:spliqo/core/theme/app_colors.dart';

/// Centralized gradients for crystal glass, primary actions, and playful cards.
abstract final class AppGradients {
  /// Primary vibrant radiance (Violet to Berry Pink, >= 4.5:1 with white text)
  static const LinearGradient primaryRadiance = LinearGradient(
    colors: [AppColors.radiantViolet, Color(0xFFDB2777), Color(0xFFE11D48)],
  );

  /// Secondary candy aura (Electric Sky to Radiant Violet)
  static const LinearGradient electricAura = LinearGradient(
    colors: [AppColors.electricSky, AppColors.radiantVioletLight],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Mint sparkle for payment confirmation & success states
  static const LinearGradient mintSparkle = LinearGradient(
    colors: [AppColors.mintFresh, AppColors.electricSky],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Sunset gradient for warm highlights
  static const LinearGradient warmSunset = LinearGradient(
    colors: [AppColors.sunbeamAmber, AppColors.bubblegumPink],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Active pill gradient for Home tab (Deep Violet -> Radiant Violet -> Berry, >= 4.5:1 white text)
  static const LinearGradient navHomeActive = LinearGradient(
    colors: [
      AppColors.navHomeDeep,
      AppColors.radiantViolet,
      AppColors.navProfileBerry,
    ],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Active pill gradient for Activity tab (Cobalt -> Electric Azure -> Ocean Teal, >= 4.5:1 white text)
  static const LinearGradient navActivityActive = LinearGradient(
    colors: [
      AppColors.navActivityCobalt,
      AppColors.navActivityAzure,
      AppColors.navActivityTeal,
    ],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Active pill gradient for Profile tab (Deep Berry -> Vibrant Pink -> Rose Coral, >= 4.5:1 white text)
  static const LinearGradient navProfileActive = LinearGradient(
    colors: [
      AppColors.navProfileDeep,
      AppColors.navProfileBerry,
      AppColors.navProfileCoral,
    ],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Crystal Glass Specular Border Highlight
  static const LinearGradient crystalBorder = LinearGradient(
    colors: [
      Color(0x99FFFFFF),
      Color(0x1AFFFFFF),
      Color(0x0DFFFFFF),
      Color(0x4DFFFFFF),
    ],
    stops: [0.0, 0.4, 0.7, 1.0],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Dark Crystal Specular Border Highlight
  static const LinearGradient crystalBorderDark = LinearGradient(
    colors: [
      Color(0x4DFFFFFF),
      Color(0x0DFFFFFF),
      Color(0x05FFFFFF),
      Color(0x26FFFFFF),
    ],
    stops: [0.0, 0.4, 0.7, 1.0],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}
