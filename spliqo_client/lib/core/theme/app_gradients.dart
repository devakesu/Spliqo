import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_colors.dart';

/// Centralized tonal gradients for Spliqo.
///
/// Uses restrained, same-hue tonal transitions with >= 4.5:1 contrast against
/// white foreground text. Avoids multi-hue violet/cyan/pink AI-template washes.
abstract final class AppGradients {
  /// Primary brand tonal gradient (Deep Emerald -> Emerald, >= 5.4:1 with white text).
  static const LinearGradient primaryAction = LinearGradient(
    colors: [AppColors.brandPrimaryDeep, AppColors.brandPrimary],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Secondary ocean-teal tonal gradient (Deep Ocean -> Ocean Blue, >= 5.9:1 with white text).
  static const LinearGradient secondaryOcean = LinearGradient(
    colors: [AppColors.oceanBlueDeep, AppColors.oceanBlue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Success confirmation tonal gradient (Deep Emerald -> Teal, >= 5.4:1 with white text).
  static const LinearGradient successConfirm = LinearGradient(
    colors: [AppColors.brandPrimaryDeep, AppColors.tealAccent],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Destructive / error tonal gradient (Red Deep -> Red, >= 4.8:1 with white text).
  static const LinearGradient errorBanner = LinearGradient(
    colors: [AppColors.errorRedDeep, AppColors.errorRed],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Active pill gradient for Home tab (Emerald, >= 5.4:1 with white text).
  static const LinearGradient navHomeActive = LinearGradient(
    colors: [AppColors.brandPrimaryDeep, AppColors.brandPrimary],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Active pill gradient for Activity tab (Ocean Blue, >= 5.9:1 with white text).
  static const LinearGradient navActivityActive = LinearGradient(
    colors: [AppColors.oceanBlueDeep, AppColors.oceanBlue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Active pill gradient for Profile tab (Warm Terracotta, >= 5.1:1 with white text).
  static const LinearGradient navProfileActive = LinearGradient(
    colors: [AppColors.terracottaDeep, AppColors.terracotta],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Split category tile — Food (Terracotta Deep -> Terracotta, >= 5.18:1 with white).
  static const LinearGradient categoryFood = LinearGradient(
    colors: [AppColors.terracottaDeep, AppColors.terracotta],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Split category tile — Travel (Ocean Deep -> Ocean Blue, >= 5.93:1 with white).
  static const LinearGradient categoryTravel = LinearGradient(
    colors: [AppColors.oceanBlueDeep, AppColors.oceanBlue],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Split category tile — Subscriptions (Emerald Deep -> Emerald, >= 5.48:1 with white).
  static const LinearGradient categorySubscriptions = LinearGradient(
    colors: [AppColors.brandPrimaryDeep, AppColors.brandPrimary],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// Split category tile — Others (Berry Deep -> Berry, >= 6.04:1 with white).
  static const LinearGradient categoryOthers = LinearGradient(
    colors: [AppColors.berryDeep, AppColors.berry],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}
