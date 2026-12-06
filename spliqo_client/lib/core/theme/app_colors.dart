import 'package:flutter/material.dart';

/// Centralized color palette for Spliqo.
/// Modern, aesthetic, colourful and cute fintech aesthetic.
abstract final class AppColors {
  // Brand Radiant Accents
  static const Color radiantViolet = Color(0xFF7C3AED);
  static const Color radiantVioletLight = Color(0xFF8B5CF6);
  static const Color radiantVioletSoft = Color(0xFFEDE9FE);

  static const Color bubblegumPink = Color(0xFFEC4899);
  static const Color bubblegumPinkLight = Color(0xFFF472B6);
  static const Color bubblegumPinkSoft = Color(0xFFFDF2F8);

  static const Color electricSky = Color(0xFF0EA5E9);
  static const Color electricSkyLight = Color(0xFF38BDF8);
  static const Color electricSkySoft = Color(0xFFF0F9FF);

  static const Color mintFresh = Color(0xFF10B981);
  static const Color mintFreshLight = Color(0xFF34D399);
  static const Color mintFreshSoft = Color(0xFFECFDF5);

  static const Color sunbeamAmber = Color(0xFFF59E0B);
  static const Color sunbeamAmberLight = Color(0xFFFBBF24);
  static const Color sunbeamAmberSoft = Color(0xFFFFFBEB);

  // Neutral & Canvas (Light)
  static const Color canvasLight = Color(0xFFF8FAFC);
  static const Color surfaceLight = Color(0xFFFFFFFF);
  static const Color surfaceVariantLight = Color(0xFFF1F5F9);
  static const Color authCanvasLightTop = Color(0xFFFFF5F8);
  static const Color authCanvasLightMid = Color(0xFFFAF7FD);
  static const Color authCanvasLightBottom = Color(0xFFF5F8FF);

  // Neutral & Canvas (Dark)
  static const Color canvasDark = Color(0xFF090D16);
  static const Color surfaceDark = Color(0xFF131A29);
  static const Color surfaceVariantDark = Color(0xFF1E293B);
  static const Color authCanvasDarkTop = Color(0xFF0F0C1B);
  static const Color authCanvasDarkMid = Color(0xFF110E20);
  static const Color authCanvasDarkBottom = Color(0xFF0A0815);
  static const Color authSurfaceDark = Color(0xFF18132B);
  static const Color authInputDark = Color(0xFF120E22);
  static const Color authBorderDark = Color(0xFF352A56);

  // Typography Colors (WCAG AA compliant on respective surfaces)
  static const Color textPrimaryLight = Color(0xFF0F172A);
  static const Color textSecondaryLight = Color(0xFF475569);
  static const Color textMutedLight = Color(0xFF64748B);

  static const Color textPrimaryDark = Color(0xFFF8FAFC);
  static const Color textSecondaryDark = Color(0xFFCBD5E1);
  static const Color textMutedDark = Color(0xFF94A3B8);

  // Crystal Glass Tints & Specular Highlights
  static const Color crystalFrostLight = Color(0xCCFFFFFF);
  static const Color crystalFrostDark = Color(0xB3131A29);
  static const Color crystalBorderLight = Color(0x40FFFFFF);
  static const Color crystalBorderDark = Color(0x26FFFFFF);
  static const Color crystalHighlight = Color(0x80FFFFFF);

  // Liquid Glass Tints (chromatic frosted dock with warm prism depth)
  static const Color liquidGlassLightStart = Color(0xEBF6F0FF);
  static const Color liquidGlassLightMid = Color(0xF2FFFFFF);
  static const Color liquidGlassLightEnd = Color(0xEBFFF0F7);
  static const Color liquidGlassDarkStart = Color(0xE01B1535);
  static const Color liquidGlassDarkMid = Color(0xE013192D);
  static const Color liquidGlassDarkEnd = Color(0xE0231430);
  static const Color liquidGlassBorderLight = Color(0x66C4B5FD);
  static const Color liquidGlassBorderDark = Color(0x52FFFFFF);

  // Chromatic Navbar Tab Accents (WCAG AA >= 4.5:1 on active & inactive surfaces)
  static const Color navHomeDeep = Color(0xFF6D28D9);
  static const Color navHomeInkDark = Color(0xFFC4B5FD);

  static const Color navActivityDeep = Color(0xFF0369A1);
  static const Color navActivityCobalt = Color(0xFF2563EB);
  static const Color navActivityAzure = Color(0xFF0284C7);
  static const Color navActivityTeal = Color(0xFF0F766E);
  static const Color navActivityInkDark = Color(0xFF7DD3FC);

  static const Color navProfileDeep = Color(0xFFBE185D);
  static const Color navProfileBerry = Color(0xFFDB2777);
  static const Color navProfileCoral = Color(0xFFE11D48);
  static const Color navProfileInkDark = Color(0xFFF9A8D4);

  static const Color navInactiveLabelLight = Color(0xFF334155);
  static const Color navInactiveLabelDark = Color(0xFFD6DEEC);

  // State Badges
  static const Color estimatedBadgeBackground = Color(0xFFFEF3C7);
  static const Color estimatedBadgeText = Color(0xFFB45309);

  static const Color finalBadgeBackground = Color(0xFFD1FAE5);
  static const Color finalBadgeText = Color(0xFF065F46);

  static const Color errorRed = Color(0xFFEF4444);
  static const Color errorRedSoft = Color(0xFFFEF2F2);
}
