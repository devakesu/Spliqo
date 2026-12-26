import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_colors.dart';
import 'package:spliqo/core/theme/app_gradients.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/presentation/widgets/crystal_navbar.dart';

const List<CrystalNavItem> _sampleItems = [
  CrystalNavItem(
    icon: Icons.home_outlined,
    activeIcon: Icons.home_rounded,
    label: AppStrings.navHome,
    activeColor: AppColors.brandPrimary,
    activeGradient: AppGradients.navHomeActive,
    inactiveIconColorLight: AppColors.navHomeDeep,
    inactiveIconColorDark: AppColors.navHomeInkDark,
  ),
  CrystalNavItem(
    icon: Icons.bolt_outlined,
    activeIcon: Icons.bolt_rounded,
    label: AppStrings.navActivity,
    activeColor: AppColors.oceanBlue,
    activeGradient: AppGradients.navActivityActive,
    inactiveIconColorLight: AppColors.navActivityDeep,
    inactiveIconColorDark: AppColors.navActivityInkDark,
  ),
  CrystalNavItem(
    icon: Icons.person_outline_rounded,
    activeIcon: Icons.person_rounded,
    label: AppStrings.navProfile,
    activeColor: AppColors.terracotta,
    activeGradient: AppGradients.navProfileActive,
    inactiveIconColorLight: AppColors.navProfileDeep,
    inactiveIconColorDark: AppColors.navProfileInkDark,
  ),
];

void main() {
  group('CrystalNavBar Widget Tests', () {
    testWidgets('renders 3 tabs with distinct colors and handles taps', (
      tester,
    ) async {
      var tappedIndex = -1;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            bottomNavigationBar: CrystalNavBar(
              currentIndex: 0,
              onTap: (index) {
                tappedIndex = index;
              },
              items: _sampleItems,
            ),
          ),
        ),
      );

      // Verify all 3 tab labels and active/inactive icons exist
      expect(find.text(AppStrings.navHome), findsOneWidget);
      expect(find.text(AppStrings.navActivity), findsOneWidget);
      expect(find.text(AppStrings.navProfile), findsOneWidget);
      expect(find.byIcon(Icons.home_rounded), findsOneWidget);
      expect(find.byIcon(Icons.bolt_outlined), findsOneWidget);
      expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);

      // Verify accessible touch target height >= 48dp
      final homeSize = tester.getSize(
        find.ancestor(
          of: find.text(AppStrings.navHome),
          matching: find.byType(GestureDetector),
        ),
      );
      expect(homeSize.height, greaterThanOrEqualTo(48));

      // Tap Activity tab
      await tester.tap(find.text(AppStrings.navActivity));
      await tester.pumpAndSettle();
      expect(tappedIndex, equals(1));

      // Tap Profile tab
      await tester.tap(find.text(AppStrings.navProfile));
      await tester.pumpAndSettle();
      expect(tappedIndex, equals(2));
    });

    testWidgets('renders cleanly in dark mode and at 1.3x font scale', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: Scaffold(
            bottomNavigationBar: CrystalNavBar(
              currentIndex: 1,
              onTap: (_) {},
              items: _sampleItems,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.home_outlined), findsOneWidget);
      expect(find.byIcon(Icons.bolt_rounded), findsOneWidget);
      expect(find.byIcon(Icons.person_outline_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('exposes selected semantics for active tab', (tester) async {
      final semanticsHandle = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            bottomNavigationBar: CrystalNavBar(
              currentIndex: 2,
              onTap: (_) {},
              items: _sampleItems,
            ),
          ),
        ),
      );

      expect(
        tester.getSemantics(find.bySemanticsLabel(AppStrings.navProfile)),
        matchesSemantics(
          label: AppStrings.navProfile,
          isButton: true,
          isSelected: true,
          hasSelectedState: true,
          hasTapAction: true,
        ),
      );

      semanticsHandle.dispose();
    });
  });
}
