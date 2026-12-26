import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/presentation/screens/home_screen.dart';
import 'package:spliqo/presentation/widgets/others_category_dialog.dart';
import 'package:spliqo/presentation/widgets/split_category_grid.dart';
import 'package:spliqo/state/session_providers.dart';

void main() {
  group('HomeScreen category grid & condensed join CTA', () {
    testWidgets(
      'renders Start a New Split title, 2x2 category tiles, and 1-line join CTA on compact phone',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              hostDraftSessionsProvider.overrideWith((ref) async => const []),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const HomeScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.startNewSplitCTA), findsOneWidget);
        expect(find.byIcon(Icons.add_rounded), findsOneWidget);
        expect(find.byIcon(Icons.camera_alt_rounded), findsNothing);
        expect(find.byType(SplitCategoryGrid), findsOneWidget);

        expect(find.text(AppStrings.categoryFood), findsOneWidget);
        expect(find.text(AppStrings.categoryTravel), findsOneWidget);
        expect(find.text(AppStrings.categorySubscriptions), findsOneWidget);
        expect(
          find.text(AppStrings.categorySubscriptionsSubtitle),
          findsOneWidget,
        );
        expect(find.text(AppStrings.categoryOthers), findsOneWidget);
        expect(find.text(AppStrings.categoryOthersSubtitle), findsOneWidget);

        expect(find.text('Join an active Split Session'), findsOneWidget);
        expect(find.text('Enter a 6-character table code'), findsNothing);

        // Tapping Travel opens the TravelCategoryDialog with Auto/Taxi, Bus/Metro, Train.
        await tester.tap(find.text(AppStrings.categoryTravel));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.travelDialogTitle), findsOneWidget);
        expect(find.text(AppStrings.travelSubAutoTitle), findsOneWidget);
        expect(find.text(AppStrings.travelSubBusMetroTitle), findsOneWidget);
        expect(find.text(AppStrings.travelSubTrainTitle), findsOneWidget);
        await tester.tap(find.byTooltip(AppStrings.travelDialogCloseTooltip));
        await tester.pumpAndSettle();
        expect(find.byType(HomeScreen), findsOneWidget);

        // Tapping Others opens the OthersCategoryDialog with Events, Tickets, Casual Purchases.
        await tester.tap(find.text(AppStrings.categoryOthers));
        await tester.pumpAndSettle();
        expect(find.byType(OthersCategoryDialog), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(OthersCategoryDialog),
            matching: find.text(AppStrings.othersDialogTitle),
          ),
          findsOneWidget,
        );
        expect(find.text(AppStrings.othersSubEventsTitle), findsOneWidget);
        expect(find.text(AppStrings.othersSubTicketsTitle), findsOneWidget);
        expect(find.text(AppStrings.othersSubPurchasesTitle), findsOneWidget);
        await tester.tap(find.byTooltip(AppStrings.othersDialogCloseTooltip));
        await tester.pumpAndSettle();

        // Tapping Food opens the FoodBillEntryDialog.
        await tester.tap(find.text(AppStrings.categoryFood));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.foodDialogTitle), findsOneWidget);
        expect(find.text(AppStrings.foodOptionScanTitle), findsOneWidget);
        expect(find.text(AppStrings.foodOptionImportTitle), findsOneWidget);
        expect(find.text(AppStrings.foodOptionManualTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('adapts cleanly in dark mode at 1.3x text scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hostDraftSessionsProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.categorySubscriptions), findsOneWidget);
      expect(
        find.text(AppStrings.categorySubscriptionsSubtitle),
        findsOneWidget,
      );
      expect(find.text(AppStrings.categoryOthers), findsOneWidget);
      expect(find.text(AppStrings.categoryOthersSubtitle), findsOneWidget);
      expect(find.text(AppStrings.joinWithCodeCTA), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('renders proportionally on tablet width without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(840, 1180);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            hostDraftSessionsProvider.overrideWith((ref) async => const []),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const HomeScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SplitCategoryGrid), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('exposes accessible button semantics with subtitle', (
      tester,
    ) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: SplitCategoryGrid()),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.bySemanticsLabel(
            '${AppStrings.categorySubscriptions}, ${AppStrings.categorySubscriptionsSubtitle}',
          ),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel(
            '${AppStrings.categoryOthers}, ${AppStrings.categoryOthersSubtitle}',
          ),
          findsOneWidget,
        );
        expect(find.bySemanticsLabel(AppStrings.categoryFood), findsOneWidget);
        expect(
          find.bySemanticsLabel(AppStrings.categoryTravel),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      } finally {
        semanticsHandle.dispose();
      }
    });
  });
}
