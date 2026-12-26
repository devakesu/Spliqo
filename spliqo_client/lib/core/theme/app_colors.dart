import 'package:material_ui/material_ui.dart';

/// Centralized color palette for Spliqo.
///
/// Built around an Emerald, Terracotta, and Ocean-Blue fintech palette on
/// crisp slate neutrals—accessible (WCAG AA >= 4.5:1), calm, and free of
/// violet/indigo/neon AI-template hues.
abstract final class AppColors {
  // Primary Brand — Emerald
  static const Color brandPrimary = Color(0xFF047857);
  static const Color brandPrimaryDeep = Color(0xFF065F46);
  static const Color brandPrimaryBright = Color(0xFF059669);
  static const Color brandPrimaryLight = Color(0xFF34D399);
  static const Color brandPrimaryInkDark = Color(0xFF6EE7B7);
  static const Color brandPrimarySoft = Color(0xFFECFDF5);
  static const Color brandPrimaryBadgeBg = Color(0xFFD1FAE5);
  static const Color brandPrimaryBorderLight = Color(0xFFA7F3D0);

  // Secondary Brand — Warm Terracotta (dining warmth & hospitality)
  static const Color terracotta = Color(0xFFC2410C);
  static const Color terracottaDeep = Color(0xFF9A3412);
  static const Color terracottaBright = Color(0xFFEA580C);
  static const Color terracottaLight = Color(0xFFFB923C);
  static const Color terracottaInkDark = Color(0xFFFDBA74);
  static const Color terracottaSoft = Color(0xFFFFF7ED);
  static const Color terracottaBorderLight = Color(0xFFFED7AA);

  // Tertiary / Info — Ocean Blue (sync, activity, shared split cues)
  static const Color oceanBlue = Color(0xFF0369A1);
  static const Color oceanBlueDeep = Color(0xFF075985);
  static const Color oceanBlueBright = Color(0xFF0284C7);
  static const Color oceanBlueLight = Color(0xFF38BDF8);
  static const Color oceanBlueInkDark = Color(0xFF7DD3FC);
  static const Color oceanBlueSoft = Color(0xFFF0F9FF);
  static const Color oceanBlueBadgeBg = Color(0xFFE0F2FE);
  static const Color oceanBlueBorderLight = Color(0xFFBAE6FD);

  // Semantic — Teal (host absorbs / waived settlements)
  static const Color tealAccent = Color(0xFF0F766E);
  static const Color tealLight = Color(0xFF2DD4BF);
  static const Color tealInkDark = Color(0xFF5EEAD4);
  static const Color tealSoft = Color(0xFFF0FDFA);
  static const Color tealBorderLight = Color(0xFF99F6E4);

  // Semantic — Warm Amber (estimated, pending, draft, host badge)
  static const Color amberWarm = Color(0xFFB45309);
  static const Color amberDeep = Color(0xFF92400E);
  static const Color amberBright = Color(0xFFD97706);
  static const Color amberLight = Color(0xFFFBBF24);
  static const Color amberInkDark = Color(0xFFFCD34D);
  static const Color amberSoft = Color(0xFFFFFBEB);
  static const Color amberBadgeBg = Color(0xFFFEF3C7);
  static const Color amberBorderLight = Color(0xFFFCD34D);

  // Semantic — Error / Destructive / Unpaid
  static const Color errorRed = Color(0xFFDC2626);
  static const Color errorRedDeep = Color(0xFFB91C1C);
  static const Color errorRedLight = Color(0xFFF87171);
  static const Color errorRedInkDark = Color(0xFFFCA5A5);
  static const Color errorRedSoft = Color(0xFFFEF2F2);
  static const Color errorBorderLight = Color(0xFFFECACA);

  // Category Accent — Rich Berry (Others split category; distinct from orange/blue/emerald)
  static const Color berry = Color(0xFFBE185D);
  static const Color berryDeep = Color(0xFF9D174D);
  static const Color berryBright = Color(0xFFDB2777);
  static const Color berryLight = Color(0xFFF472B6);
  static const Color berryInkDark = Color(0xFFF9A8D4);
  static const Color berrySoft = Color(0xFFFDF2F8);
  static const Color berryBorderLight = Color(0xFFFBCFE8);

  // Neutral Surfaces & Borders (Light)
  static const Color canvasLight = Color(0xFFF8FAFC);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceVariantLight = Color(0xFFF1F5F9);
  static const Color authCanvasLightTop = Color(0xFFF8FAFC);
  static const Color authCanvasLightBottom = Color(0xFFF1F5F9);
  static const Color borderLight = Color(0xFFE2E8F0);
  static const Color borderStrongLight = Color(0xFFCBD5E1);
  static const Color dragHandleLight = Color(0x1F000000);

  // Neutral Surfaces & Borders (Dark)
  static const Color canvasDark = Color(0xFF0B1117);
  static const Color surfaceDark = Color(0xFF131B24);
  static const Color surfaceVariantDark = Color(0xFF1E2936);
  static const Color inputSurfaceDark = Color(0xFF0F161E);
  static const Color authCanvasDarkTop = Color(0xFF0B1117);
  static const Color authCanvasDarkBottom = Color(0xFF101821);
  static const Color borderDark = Color(0xFF2A3644);
  static const Color borderStrongDark = Color(0xFF3B4959);
  static const Color dragHandleDark = Color(0x3DFFFFFF);

  // Solid opaque dark tonal fills (pre-blended over surfaceDark #131B24)
  static const Color brandPrimarySoftDark = Color(0xFF0E2C25);
  static const Color brandPrimaryBadgeBgDark = Color(0xFF10382E);
  static const Color terracottaSoftDark = Color(0xFF2D1B14);
  static const Color oceanBlueSoftDark = Color(0xFF0E2538);
  static const Color amberSoftDark = Color(0xFF2C2111);
  static const Color amberBadgeBgDark = Color(0xFF382912);
  static const Color tealSoftDark = Color(0xFF0F2B2C);
  static const Color errorRedSoftDark = Color(0xFF2D171C);
  static const Color berrySoftDark = Color(0xFF2D1422);

  // Solid opaque disabled button fills & foregrounds
  static const Color disabledBgLight = Color(0xFFE2E8F0);
  static const Color disabledFgLight = Color(0xFF64748B);
  static const Color disabledBgDark = Color(0xFF1F2B38);
  static const Color disabledFgDark = Color(0xFF8395A8);

  // Typography Colors (WCAG AA compliant on respective surfaces)
  static const Color textPrimaryLight = Color(0xFF0F172A);
  static const Color textSecondaryLight = Color(0xFF475569);
  static const Color textMutedLight = Color(0xFF64748B);

  static const Color textPrimaryDark = Color(0xFFF8FAFC);
  static const Color textSecondaryDark = Color(0xFFCBD5E1);
  static const Color textMutedDark = Color(0xFF94A3B8);

  static const Color onPrimaryLight = Color(0xFFFFFFFF);
  static const Color onPrimaryDark = Color(0xFF052E16);
  static const Color white = Color(0xFFFFFFFF);
  static const Color black = Color(0xFF000000);

  // Navigation Dock Frosted Glass (Clean neutral surface, no purple/rainbow tint)
  static const Color navGlassLightStart = Color(0xF5FFFFFF);
  static const Color navGlassLightEnd = Color(0xECF8FAFC);
  static const Color navGlassDarkStart = Color(0xEC131B24);
  static const Color navGlassDarkEnd = Color(0xEC0F161E);
  static const Color navGlassBorderLight = Color(0xFFE2E8F0);
  static const Color navGlassBorderDark = Color(0xFF2A3644);

  // Navigation Tab Accents (WCAG AA >= 4.5:1 on active & inactive surfaces)
  static const Color navHomeDeep = brandPrimaryDeep;
  static const Color navHomeInkDark = brandPrimaryInkDark;

  static const Color navActivityDeep = oceanBlueDeep;
  static const Color navActivityInkDark = oceanBlueInkDark;

  static const Color navProfileDeep = terracottaDeep;
  static const Color navProfileInkDark = terracottaInkDark;

  static const Color navInactiveLabelLight = Color(0xFF334155);
  static const Color navInactiveLabelDark = Color(0xFFD6DEEC);

  // State Badges (Estimated vs Final)
  static const Color estimatedBadgeBackground = amberBadgeBg;
  static const Color estimatedBadgeText = amberDeep;

  static const Color finalBadgeBackground = brandPrimaryBadgeBg;
  static const Color finalBadgeText = brandPrimaryDeep;

  // Media / QR / Dialog Backdrops
  static const Color qrInk = Color(0xFF0F172A);
  static const Color previewBackdropDark = Color(0xFF0B1117);
  static const Color previewBackdropLight = Color(0xFF1E293B);
  static const Color previewDivider = Color(0x3DFFFFFF);
  static const Color previewHintBg = Color(0x42000000);
  static const Color previewHintFg = Color(0xB3FFFFFF);
  static const Color scrimDark = Color(0x8C000000);

  // Neutral Shadows
  static const Color shadowSoft = Color(0x0A0F172A);
  static const Color shadowMicro = Color(0x050F172A);
  static const Color shadowAmbient = Color(0x140F172A);
  static const Color shadowCrisp = Color(0x260F172A);

  // Official Google Identity Mark Colors
  static const Color googleBlue = Color(0xFF4285F4);
  static const Color googleGreen = Color(0xFF34A853);
  static const Color googleYellow = Color(0xFFFBBC05);
  static const Color googleRed = Color(0xFFEA4335);
}
