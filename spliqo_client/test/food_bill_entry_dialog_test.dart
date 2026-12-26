import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/presentation/widgets/food_bill_entry_dialog.dart';

void main() {
  group('FoodBillEntryDialog', () {
    testWidgets('returns cameraScan when Scan Receipt is tapped', (
      tester,
    ) async {
      FoodBillEntryMode? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () async {
                  selected = await FoodBillEntryDialog.show(context);
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppStrings.foodOptionScanTitle));
      await tester.pumpAndSettle();

      expect(selected, equals(FoodBillEntryMode.cameraScan));
    });

    testWidgets(
      'expands Import Bill inline and returns galleryImage or pdfImport',
      (tester) async {
        FoodBillEntryMode? selected;
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () async {
                    selected = await FoodBillEntryDialog.show(context);
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.foodOptionImportGallery), findsNothing);
        await tester.tap(find.text(AppStrings.foodOptionImportTitle));
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.foodOptionImportGallery), findsOneWidget);
        expect(find.text(AppStrings.foodOptionImportPdf), findsOneWidget);

        await tester.tap(find.text(AppStrings.foodOptionImportPdf));
        await tester.pumpAndSettle();
        expect(selected, equals(FoodBillEntryMode.pdfImport));
      },
    );

    testWidgets('renders cleanly at 1.3x text scale without overflow', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.3),
              disableAnimations: true,
            ),
            child: child!,
          ),
          home: const Scaffold(body: Center(child: FoodBillEntryDialog())),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text(AppStrings.foodOptionImportTitle));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.foodOptionManualTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
