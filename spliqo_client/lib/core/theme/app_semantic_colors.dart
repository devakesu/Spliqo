import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_colors.dart';

/// Theme-resolved semantic color tokens for Spliqo.
///
/// Centralizes light/dark contrast-checked foregrounds, soft container fills,
/// borders, and status colors so screens and widgets avoid scattered hexes
/// or ad-hoc `Colors.*` references.
@immutable
class AppSemanticColors extends ThemeExtension<AppSemanticColors> {
  const new({
    required this.canvas,
    required this.surface,
    required this.surfaceVariant,
    required this.inputFill,
    required this.border,
    required this.borderStrong,
    required this.dragHandle,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.primaryFg,
    required this.primarySoftBg,
    required this.primaryBorder,
    required this.secondaryFg,
    required this.secondarySoftBg,
    required this.secondaryBorder,
    required this.infoFg,
    required this.infoSoftBg,
    required this.infoBorder,
    required this.successFg,
    required this.successSoftBg,
    required this.successBadgeBg,
    required this.successBorder,
    required this.warningFg,
    required this.warningSoftBg,
    required this.warningBadgeBg,
    required this.warningBorder,
    required this.tealFg,
    required this.tealSoftBg,
    required this.tealBorder,
    required this.errorFg,
    required this.errorSoftBg,
    required this.errorBorder,
    required this.berryFg,
    required this.berrySoftBg,
    required this.berryBorder,
    required this.actionPrimaryBg,
    required this.actionInfoBg,
    required this.actionSecondaryBg,
    required this.actionWarningBg,
    required this.actionTealBg,
    required this.actionErrorBg,
    required this.actionBerryBg,
    required this.actionDisabledBg,
    required this.actionDisabledFg,
    required this.neutralBadgeBg,
    required this.neutralBadgeFg,
    required this.hostAvatarBg,
    required this.guestAvatarBg,
    required this.avatarText,
    required this.glassStart,
    required this.glassEnd,
    required this.glassBorder,
    required this.navInactiveLabel,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceVariant;
  final Color inputFill;
  final Color border;
  final Color borderStrong;
  final Color dragHandle;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color primaryFg;
  final Color primarySoftBg;
  final Color primaryBorder;
  final Color secondaryFg;
  final Color secondarySoftBg;
  final Color secondaryBorder;
  final Color infoFg;
  final Color infoSoftBg;
  final Color infoBorder;
  final Color successFg;
  final Color successSoftBg;
  final Color successBadgeBg;
  final Color successBorder;
  final Color warningFg;
  final Color warningSoftBg;
  final Color warningBadgeBg;
  final Color warningBorder;
  final Color tealFg;
  final Color tealSoftBg;
  final Color tealBorder;
  final Color errorFg;
  final Color errorSoftBg;
  final Color errorBorder;
  final Color berryFg;
  final Color berrySoftBg;
  final Color berryBorder;
  final Color actionPrimaryBg;
  final Color actionInfoBg;
  final Color actionSecondaryBg;
  final Color actionWarningBg;
  final Color actionTealBg;
  final Color actionErrorBg;
  final Color actionBerryBg;
  final Color actionDisabledBg;
  final Color actionDisabledFg;
  final Color neutralBadgeBg;
  final Color neutralBadgeFg;
  final Color hostAvatarBg;
  final Color guestAvatarBg;
  final Color avatarText;
  final Color glassStart;
  final Color glassEnd;
  final Color glassBorder;
  final Color navInactiveLabel;

  static const AppSemanticColors light = AppSemanticColors(
    canvas: AppColors.canvasLight,
    surface: AppColors.surfaceLight,
    surfaceVariant: AppColors.surfaceVariantLight,
    inputFill: AppColors.surfaceLight,
    border: AppColors.borderLight,
    borderStrong: AppColors.borderStrongLight,
    dragHandle: AppColors.dragHandleLight,
    textPrimary: AppColors.textPrimaryLight,
    textSecondary: AppColors.textSecondaryLight,
    textMuted: AppColors.textMutedLight,
    primaryFg: AppColors.brandPrimaryDeep,
    primarySoftBg: AppColors.brandPrimarySoft,
    primaryBorder: AppColors.brandPrimaryBorderLight,
    secondaryFg: AppColors.terracottaDeep,
    secondarySoftBg: AppColors.terracottaSoft,
    secondaryBorder: AppColors.terracottaBorderLight,
    infoFg: AppColors.oceanBlue,
    infoSoftBg: AppColors.oceanBlueSoft,
    infoBorder: AppColors.oceanBlueBorderLight,
    successFg: AppColors.brandPrimaryDeep,
    successSoftBg: AppColors.brandPrimarySoft,
    successBadgeBg: AppColors.brandPrimaryBadgeBg,
    successBorder: AppColors.brandPrimaryBorderLight,
    warningFg: AppColors.amberDeep,
    warningSoftBg: AppColors.amberSoft,
    warningBadgeBg: AppColors.amberBadgeBg,
    warningBorder: AppColors.amberBorderLight,
    tealFg: AppColors.tealAccent,
    tealSoftBg: AppColors.tealSoft,
    tealBorder: AppColors.tealBorderLight,
    errorFg: AppColors.errorRedDeep,
    errorSoftBg: AppColors.errorRedSoft,
    errorBorder: AppColors.errorBorderLight,
    berryFg: AppColors.berryDeep,
    berrySoftBg: AppColors.berrySoft,
    berryBorder: AppColors.berryBorderLight,
    actionPrimaryBg: AppColors.brandPrimary,
    actionInfoBg: AppColors.oceanBlue,
    actionSecondaryBg: AppColors.terracotta,
    actionWarningBg: AppColors.amberWarm,
    actionTealBg: AppColors.tealAccent,
    actionErrorBg: AppColors.errorRedDeep,
    actionBerryBg: AppColors.berry,
    actionDisabledBg: AppColors.disabledBgLight,
    actionDisabledFg: AppColors.disabledFgLight,
    neutralBadgeBg: AppColors.surfaceVariantLight,
    neutralBadgeFg: AppColors.textSecondaryLight,
    hostAvatarBg: AppColors.amberWarm,
    guestAvatarBg: AppColors.oceanBlue,
    avatarText: AppColors.white,
    glassStart: AppColors.navGlassLightStart,
    glassEnd: AppColors.navGlassLightEnd,
    glassBorder: AppColors.navGlassBorderLight,
    navInactiveLabel: AppColors.navInactiveLabelLight,
  );

  static final AppSemanticColors dark = AppSemanticColors(
    canvas: AppColors.canvasDark,
    surface: AppColors.surfaceDark,
    surfaceVariant: AppColors.surfaceVariantDark,
    inputFill: AppColors.inputSurfaceDark,
    border: AppColors.borderDark,
    borderStrong: AppColors.borderStrongDark,
    dragHandle: AppColors.dragHandleDark,
    textPrimary: AppColors.textPrimaryDark,
    textSecondary: AppColors.textSecondaryDark,
    textMuted: AppColors.textMutedDark,
    primaryFg: AppColors.brandPrimaryInkDark,
    primarySoftBg: AppColors.brandPrimarySoftDark,
    primaryBorder: AppColors.brandPrimaryLight.withValues(alpha: 0.36),
    secondaryFg: AppColors.terracottaInkDark,
    secondarySoftBg: AppColors.terracottaSoftDark,
    secondaryBorder: AppColors.terracottaLight.withValues(alpha: 0.36),
    infoFg: AppColors.oceanBlueInkDark,
    infoSoftBg: AppColors.oceanBlueSoftDark,
    infoBorder: AppColors.oceanBlueLight.withValues(alpha: 0.36),
    successFg: AppColors.brandPrimaryInkDark,
    successSoftBg: AppColors.brandPrimarySoftDark,
    successBadgeBg: AppColors.brandPrimaryBadgeBgDark,
    successBorder: AppColors.brandPrimaryLight.withValues(alpha: 0.36),
    warningFg: AppColors.amberInkDark,
    warningSoftBg: AppColors.amberSoftDark,
    warningBadgeBg: AppColors.amberBadgeBgDark,
    warningBorder: AppColors.amberLight.withValues(alpha: 0.38),
    tealFg: AppColors.tealInkDark,
    tealSoftBg: AppColors.tealSoftDark,
    tealBorder: AppColors.tealLight.withValues(alpha: 0.36),
    errorFg: AppColors.errorRedInkDark,
    errorSoftBg: AppColors.errorRedSoftDark,
    errorBorder: AppColors.errorRedLight.withValues(alpha: 0.38),
    berryFg: AppColors.berryInkDark,
    berrySoftBg: AppColors.berrySoftDark,
    berryBorder: AppColors.berryLight.withValues(alpha: 0.38),
    actionPrimaryBg: AppColors.brandPrimary,
    actionInfoBg: AppColors.oceanBlue,
    actionSecondaryBg: AppColors.terracotta,
    actionWarningBg: AppColors.amberWarm,
    actionTealBg: AppColors.tealAccent,
    actionErrorBg: AppColors.errorRedDeep,
    actionBerryBg: AppColors.berry,
    actionDisabledBg: AppColors.disabledBgDark,
    actionDisabledFg: AppColors.disabledFgDark,
    neutralBadgeBg: AppColors.surfaceVariantDark,
    neutralBadgeFg: AppColors.textSecondaryDark,
    hostAvatarBg: AppColors.amberWarm,
    guestAvatarBg: AppColors.oceanBlue,
    avatarText: AppColors.white,
    glassStart: AppColors.navGlassDarkStart,
    glassEnd: AppColors.navGlassDarkEnd,
    glassBorder: AppColors.navGlassBorderDark,
    navInactiveLabel: AppColors.navInactiveLabelDark,
  );

  /// Resolves [AppSemanticColors] from [Theme.of(context)], falling back safely
  /// to [light] or [dark] when a test uses a stock `ThemeData`.
  static AppSemanticColors of(BuildContext context) {
    final ext = Theme.of(context).extension<AppSemanticColors>();
    if (ext != null) {
      return ext;
    }
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  /// Resolves an accessible foreground color for any brand accent on the active theme.
  Color readableAccent(Color accent) {
    final isDark = canvas == AppColors.canvasDark;
    if (accent == AppColors.brandPrimary ||
        accent == AppColors.brandPrimaryLight ||
        accent == AppColors.brandPrimaryDeep) {
      return isDark
          ? AppColors.brandPrimaryInkDark
          : AppColors.brandPrimaryDeep;
    }
    if (accent == AppColors.terracotta ||
        accent == AppColors.terracottaLight ||
        accent == AppColors.terracottaDeep) {
      return isDark ? AppColors.terracottaInkDark : AppColors.terracottaDeep;
    }
    if (accent == AppColors.oceanBlue ||
        accent == AppColors.oceanBlueLight ||
        accent == AppColors.oceanBlueDeep) {
      return isDark ? AppColors.oceanBlueInkDark : AppColors.oceanBlue;
    }
    if (accent == AppColors.tealAccent || accent == AppColors.tealLight) {
      return isDark ? AppColors.tealInkDark : AppColors.tealAccent;
    }
    return isDark ? AppColors.amberInkDark : AppColors.amberDeep;
  }

  @override
  AppSemanticColors copyWith({
    Color? canvas,
    Color? surface,
    Color? surfaceVariant,
    Color? inputFill,
    Color? border,
    Color? borderStrong,
    Color? dragHandle,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? primaryFg,
    Color? primarySoftBg,
    Color? primaryBorder,
    Color? secondaryFg,
    Color? secondarySoftBg,
    Color? secondaryBorder,
    Color? infoFg,
    Color? infoSoftBg,
    Color? infoBorder,
    Color? successFg,
    Color? successSoftBg,
    Color? successBadgeBg,
    Color? successBorder,
    Color? warningFg,
    Color? warningSoftBg,
    Color? warningBadgeBg,
    Color? warningBorder,
    Color? tealFg,
    Color? tealSoftBg,
    Color? tealBorder,
    Color? errorFg,
    Color? errorSoftBg,
    Color? errorBorder,
    Color? berryFg,
    Color? berrySoftBg,
    Color? berryBorder,
    Color? actionPrimaryBg,
    Color? actionInfoBg,
    Color? actionSecondaryBg,
    Color? actionWarningBg,
    Color? actionTealBg,
    Color? actionErrorBg,
    Color? actionBerryBg,
    Color? actionDisabledBg,
    Color? actionDisabledFg,
    Color? neutralBadgeBg,
    Color? neutralBadgeFg,
    Color? hostAvatarBg,
    Color? guestAvatarBg,
    Color? avatarText,
    Color? glassStart,
    Color? glassEnd,
    Color? glassBorder,
    Color? navInactiveLabel,
  }) {
    return AppSemanticColors(
      canvas: canvas ?? this.canvas,
      surface: surface ?? this.surface,
      surfaceVariant: surfaceVariant ?? this.surfaceVariant,
      inputFill: inputFill ?? this.inputFill,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      dragHandle: dragHandle ?? this.dragHandle,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      primaryFg: primaryFg ?? this.primaryFg,
      primarySoftBg: primarySoftBg ?? this.primarySoftBg,
      primaryBorder: primaryBorder ?? this.primaryBorder,
      secondaryFg: secondaryFg ?? this.secondaryFg,
      secondarySoftBg: secondarySoftBg ?? this.secondarySoftBg,
      secondaryBorder: secondaryBorder ?? this.secondaryBorder,
      infoFg: infoFg ?? this.infoFg,
      infoSoftBg: infoSoftBg ?? this.infoSoftBg,
      infoBorder: infoBorder ?? this.infoBorder,
      successFg: successFg ?? this.successFg,
      successSoftBg: successSoftBg ?? this.successSoftBg,
      successBadgeBg: successBadgeBg ?? this.successBadgeBg,
      successBorder: successBorder ?? this.successBorder,
      warningFg: warningFg ?? this.warningFg,
      warningSoftBg: warningSoftBg ?? this.warningSoftBg,
      warningBadgeBg: warningBadgeBg ?? this.warningBadgeBg,
      warningBorder: warningBorder ?? this.warningBorder,
      tealFg: tealFg ?? this.tealFg,
      tealSoftBg: tealSoftBg ?? this.tealSoftBg,
      tealBorder: tealBorder ?? this.tealBorder,
      errorFg: errorFg ?? this.errorFg,
      errorSoftBg: errorSoftBg ?? this.errorSoftBg,
      errorBorder: errorBorder ?? this.errorBorder,
      berryFg: berryFg ?? this.berryFg,
      berrySoftBg: berrySoftBg ?? this.berrySoftBg,
      berryBorder: berryBorder ?? this.berryBorder,
      actionPrimaryBg: actionPrimaryBg ?? this.actionPrimaryBg,
      actionInfoBg: actionInfoBg ?? this.actionInfoBg,
      actionSecondaryBg: actionSecondaryBg ?? this.actionSecondaryBg,
      actionWarningBg: actionWarningBg ?? this.actionWarningBg,
      actionTealBg: actionTealBg ?? this.actionTealBg,
      actionErrorBg: actionErrorBg ?? this.actionErrorBg,
      actionBerryBg: actionBerryBg ?? this.actionBerryBg,
      actionDisabledBg: actionDisabledBg ?? this.actionDisabledBg,
      actionDisabledFg: actionDisabledFg ?? this.actionDisabledFg,
      neutralBadgeBg: neutralBadgeBg ?? this.neutralBadgeBg,
      neutralBadgeFg: neutralBadgeFg ?? this.neutralBadgeFg,
      hostAvatarBg: hostAvatarBg ?? this.hostAvatarBg,
      guestAvatarBg: guestAvatarBg ?? this.guestAvatarBg,
      avatarText: avatarText ?? this.avatarText,
      glassStart: glassStart ?? this.glassStart,
      glassEnd: glassEnd ?? this.glassEnd,
      glassBorder: glassBorder ?? this.glassBorder,
      navInactiveLabel: navInactiveLabel ?? this.navInactiveLabel,
    );
  }

  @override
  AppSemanticColors lerp(covariant AppSemanticColors? other, double t) {
    if (other == null) {
      return this;
    }
    return AppSemanticColors(
      canvas: Color.lerp(canvas, other.canvas, t) ?? canvas,
      surface: Color.lerp(surface, other.surface, t) ?? surface,
      surfaceVariant:
          Color.lerp(surfaceVariant, other.surfaceVariant, t) ?? surfaceVariant,
      inputFill: Color.lerp(inputFill, other.inputFill, t) ?? inputFill,
      border: Color.lerp(border, other.border, t) ?? border,
      borderStrong:
          Color.lerp(borderStrong, other.borderStrong, t) ?? borderStrong,
      dragHandle: Color.lerp(dragHandle, other.dragHandle, t) ?? dragHandle,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t) ?? textPrimary,
      textSecondary:
          Color.lerp(textSecondary, other.textSecondary, t) ?? textSecondary,
      textMuted: Color.lerp(textMuted, other.textMuted, t) ?? textMuted,
      primaryFg: Color.lerp(primaryFg, other.primaryFg, t) ?? primaryFg,
      primarySoftBg:
          Color.lerp(primarySoftBg, other.primarySoftBg, t) ?? primarySoftBg,
      primaryBorder:
          Color.lerp(primaryBorder, other.primaryBorder, t) ?? primaryBorder,
      secondaryFg: Color.lerp(secondaryFg, other.secondaryFg, t) ?? secondaryFg,
      secondarySoftBg:
          Color.lerp(secondarySoftBg, other.secondarySoftBg, t) ??
          secondarySoftBg,
      secondaryBorder:
          Color.lerp(secondaryBorder, other.secondaryBorder, t) ??
          secondaryBorder,
      infoFg: Color.lerp(infoFg, other.infoFg, t) ?? infoFg,
      infoSoftBg: Color.lerp(infoSoftBg, other.infoSoftBg, t) ?? infoSoftBg,
      infoBorder: Color.lerp(infoBorder, other.infoBorder, t) ?? infoBorder,
      successFg: Color.lerp(successFg, other.successFg, t) ?? successFg,
      successSoftBg:
          Color.lerp(successSoftBg, other.successSoftBg, t) ?? successSoftBg,
      successBadgeBg:
          Color.lerp(successBadgeBg, other.successBadgeBg, t) ?? successBadgeBg,
      successBorder:
          Color.lerp(successBorder, other.successBorder, t) ?? successBorder,
      warningFg: Color.lerp(warningFg, other.warningFg, t) ?? warningFg,
      warningSoftBg:
          Color.lerp(warningSoftBg, other.warningSoftBg, t) ?? warningSoftBg,
      warningBadgeBg:
          Color.lerp(warningBadgeBg, other.warningBadgeBg, t) ?? warningBadgeBg,
      warningBorder:
          Color.lerp(warningBorder, other.warningBorder, t) ?? warningBorder,
      tealFg: Color.lerp(tealFg, other.tealFg, t) ?? tealFg,
      tealSoftBg: Color.lerp(tealSoftBg, other.tealSoftBg, t) ?? tealSoftBg,
      tealBorder: Color.lerp(tealBorder, other.tealBorder, t) ?? tealBorder,
      errorFg: Color.lerp(errorFg, other.errorFg, t) ?? errorFg,
      errorSoftBg: Color.lerp(errorSoftBg, other.errorSoftBg, t) ?? errorSoftBg,
      errorBorder: Color.lerp(errorBorder, other.errorBorder, t) ?? errorBorder,
      berryFg: Color.lerp(berryFg, other.berryFg, t) ?? berryFg,
      berrySoftBg: Color.lerp(berrySoftBg, other.berrySoftBg, t) ?? berrySoftBg,
      berryBorder: Color.lerp(berryBorder, other.berryBorder, t) ?? berryBorder,
      actionPrimaryBg:
          Color.lerp(actionPrimaryBg, other.actionPrimaryBg, t) ??
          actionPrimaryBg,
      actionInfoBg:
          Color.lerp(actionInfoBg, other.actionInfoBg, t) ?? actionInfoBg,
      actionSecondaryBg:
          Color.lerp(actionSecondaryBg, other.actionSecondaryBg, t) ??
          actionSecondaryBg,
      actionWarningBg:
          Color.lerp(actionWarningBg, other.actionWarningBg, t) ??
          actionWarningBg,
      actionTealBg:
          Color.lerp(actionTealBg, other.actionTealBg, t) ?? actionTealBg,
      actionErrorBg:
          Color.lerp(actionErrorBg, other.actionErrorBg, t) ?? actionErrorBg,
      actionBerryBg:
          Color.lerp(actionBerryBg, other.actionBerryBg, t) ?? actionBerryBg,
      actionDisabledBg:
          Color.lerp(actionDisabledBg, other.actionDisabledBg, t) ??
          actionDisabledBg,
      actionDisabledFg:
          Color.lerp(actionDisabledFg, other.actionDisabledFg, t) ??
          actionDisabledFg,
      neutralBadgeBg:
          Color.lerp(neutralBadgeBg, other.neutralBadgeBg, t) ?? neutralBadgeBg,
      neutralBadgeFg:
          Color.lerp(neutralBadgeFg, other.neutralBadgeFg, t) ?? neutralBadgeFg,
      hostAvatarBg:
          Color.lerp(hostAvatarBg, other.hostAvatarBg, t) ?? hostAvatarBg,
      guestAvatarBg:
          Color.lerp(guestAvatarBg, other.guestAvatarBg, t) ?? guestAvatarBg,
      avatarText: Color.lerp(avatarText, other.avatarText, t) ?? avatarText,
      glassStart: Color.lerp(glassStart, other.glassStart, t) ?? glassStart,
      glassEnd: Color.lerp(glassEnd, other.glassEnd, t) ?? glassEnd,
      glassBorder: Color.lerp(glassBorder, other.glassBorder, t) ?? glassBorder,
      navInactiveLabel:
          Color.lerp(navInactiveLabel, other.navInactiveLabel, t) ??
          navInactiveLabel,
    );
  }
}
