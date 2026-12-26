import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_colors.dart';

/// Spacing design tokens.
abstract final class AppSpacing {
  static const double xxs = 2;
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double xxl = 48;
}

/// Shared adaptive layout constraints ensuring pixel-consistent alignment
/// across all root tabs, split forms, live rooms, review, and settlement screens.
abstract final class AppLayout {
  static const double maxContentWidth = 720;
  static const double tabHorizontalPadding = AppSpacing.md + 4;
  static const double pageHorizontalPadding = AppSpacing.md;
}

/// Corner radius design tokens.
abstract final class AppRadius {
  static const double xs = 6;
  static const double sm = 10;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
  static const double crystal = 36;
  static const double full = 999;

  static const BorderRadius roundedXs = BorderRadius.all(Radius.circular(xs));
  static const BorderRadius roundedSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius roundedMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius roundedLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius roundedXl = BorderRadius.all(Radius.circular(xl));
  static const BorderRadius roundedCrystal = BorderRadius.all(
    Radius.circular(crystal),
  );
  static const BorderRadius roundedFull = BorderRadius.all(
    Radius.circular(full),
  );
}

/// Shadow & elevation tokens using clean neutral elevation rather than colored halos.
abstract final class AppShadows {
  static const List<BoxShadow> softCard = [
    BoxShadow(
      color: AppColors.shadowSoft,
      blurRadius: 12,
      offset: Offset(0, 4),
    ),
    BoxShadow(
      color: AppColors.shadowMicro,
      blurRadius: 4,
      offset: Offset(0, 1),
    ),
  ];

  static const List<BoxShadow> floatingSurface = [
    BoxShadow(
      color: AppColors.shadowAmbient,
      blurRadius: 20,
      offset: Offset(0, 8),
    ),
    BoxShadow(color: AppColors.shadowSoft, blurRadius: 8, offset: Offset(0, 2)),
  ];

  static const List<BoxShadow> subtleElevation = [
    BoxShadow(
      color: AppColors.shadowAmbient,
      blurRadius: 16,
      offset: Offset(0, 6),
    ),
  ];
}
