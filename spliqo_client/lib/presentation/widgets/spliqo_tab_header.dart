import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/constants/app_tokens.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';

/// Modern, cohesive top header shared across the 3 root navigation tabs.
///
/// Displays the framed Spliqo brand mark, a two-line title/subtitle lockup,
/// and an optional trailing action (such as sign-out on the Profile tab).
class SpliqoTabHeader extends StatelessWidget implements PreferredSizeWidget {
  const new({
    required this.title,
    this.subtitle,
    this.titleMaxLines = 1,
    this.trailing,
    this.enableLogoHero = false,
    super.key,
  });

  final String title;
  final String? subtitle;
  final int titleMaxLines;
  final Widget? trailing;
  final bool enableLogoHero;

  static const double _toolbarHeight = 74;

  @override
  Size get preferredSize => const Size.fromHeight(_toolbarHeight);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AppSemanticColors.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final logo = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        borderRadius:
            AppRadius.roundedSm + const BorderRadius.all(Radius.circular(2)),
        border: Border.all(color: colors.border, width: 1.2),
        boxShadow: isDark ? null : AppShadows.softCard,
      ),
      child: ClipRRect(
        borderRadius: AppRadius.roundedSm,
        child: Image.asset(
          'assets/images/spliqo_logo.png',
          width: 40,
          height: 40,
          fit: BoxFit.cover,
          semanticLabel: AppStrings.appName,
        ),
      ),
    );

    final canPop = Navigator.maybeOf(context)?.canPop() ?? false;

    return AppBar(
      toolbarHeight: _toolbarHeight,
      centerTitle: false,
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: canPop ? 0 : AppSpacing.md,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Divider(height: 1, thickness: 1, color: colors.border),
      ),
      title: Row(
        children: [
          if (enableLogoHero)
            Hero(tag: 'spliqo-brand-logo', child: logo)
          else
            logo,
          const SizedBox(width: AppSpacing.sm + 4),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: titleMaxLines,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontSize: subtitle == null ? 18 : 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    height: 1.15,
                    color: colors.textPrimary,
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      height: 1.2,
                      color: colors.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      actions: trailing != null
          ? [
              Padding(
                padding: const EdgeInsets.only(right: AppSpacing.md),
                child: trailing,
              ),
            ]
          : null,
    );
  }
}
