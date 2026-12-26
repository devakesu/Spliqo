import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/errors/failures.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/domain/models/parse_receipt_result.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/presentation/screens/food_bill_form_screen.dart';
import 'package:spliqo/state/session_providers.dart';

import 'flow_test.dart';
import 'helpers/calculator_test_helper.dart';
import 'secure_storage_test.dart';

void main() {
  group('FoodBillFormScreen', () {
    late FakeFlutterSecureStorage fakeStorage;
    late SecureStorageService secureStorageService;

    const sampleParsedSession = SessionModel(
      id: 'sess-ai-1',
      hostId: 'host-1',
      title: 'Paragon Restaurant #INV-482',
      currency: 'INR',
      subtotalPaise: 61000,
      taxPaise: 3050,
      serviceChargePaise: 2000,
      discountPaise: 1000,
      roundOffPaise: -50,
      totalPaise: 65000,
      status: SessionStatus.draft,
      revision: 0,
      billMetadata: {
        'Invoice No': 'INV-482',
        'GSTIN': '32AABCP1234A1Z5',
        'Payment Method': 'UPI',
      },
      items: [
        BillItemModel(
          id: 'b1',
          sessionId: 'sess-ai-1',
          position: 0,
          name: 'Butter Chicken',
          pricePaise: 45000,
        ),
        BillItemModel(
          id: 'b2',
          sessionId: 'sess-ai-1',
          position: 1,
          name: 'Garlic Naan #1',
          pricePaise: 8000,
        ),
        BillItemModel(
          id: 'b3',
          sessionId: 'sess-ai-1',
          position: 2,
          name: 'Garlic Naan #2',
          pricePaise: 8000,
        ),
      ],
    );

    final validJpeg = Uint8List.fromList([
      0xFF,
      0xD8,
      0xFF,
      0xE0,
      0x00,
      0x10,
      0x4A,
      0x46,
      0x49,
      0x46,
      0x00,
    ]);

    setUp(() {
      fakeStorage = FakeFlutterSecureStorage();
      secureStorageService = SecureStorageService(storage: fakeStorage);
    });

    testWidgets(
      'manual mode calculates integer totals, GST, discount, round-off and saves draft',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'MTR Indiranagar',
        );
        await tester.enterText(
          find.byKey(const ValueKey('dish_name_item_0')),
          'Masala Dosa',
        );
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('dish_price_item_0')),
          '200.00',
        );
        // Increment qty from 1 -> 2 (subtotal = ₹400.00)
        await tester.tap(find.byKey(const ValueKey('qty_inc_item_0')));
        await tester.pumpAndSettle();

        // Select 12% GST (₹48.00)
        await tester.tap(find.byKey(const ValueKey('gst_slab_1200')));
        await tester.pumpAndSettle();

        // Toggle Service Charge (₹20.00) + Discount (₹10.00) + Round-off (-₹0.50)
        await tester.tap(find.byKey(const ValueKey('toggle_service_charge')));
        await tester.tap(find.byKey(const ValueKey('toggle_discount')));
        await tester.tap(find.byKey(const ValueKey('toggle_round_off')));
        await tester.pumpAndSettle();

        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('service_charge_field')),
          '20.00',
        );
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('discount_field')),
          '10.00',
        );
        await tester.tap(find.byKey(const ValueKey('round_off_sign_toggle')));
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('round_off_field')),
          '0.50',
        );
        await tester.pumpAndSettle();

        // Expected total = 40000 + 4800 + 2000 - 1000 - 50 = 45750 (₹457.50)
        expect(find.text('₹457.50'), findsWidgets);

        await tester.tap(find.text(AppStrings.foodBillSummaryHeader));
        await tester.pumpAndSettle();

        // Auto-create ran on calculator Apply; subsequent edits flowed via PATCH.
        expect(fakeRepo.createdDraftPayloads.length, equals(1));
        final created = fakeRepo.createdDraftPayloads.single;
        expect(created['title'], equals('MTR Indiranagar'));

        // Latest persisted state (initial POST merged with partial PATCHes) matches exact integer totals.
        expect(fakeRepo.patchedDraftPayloads, isNotEmpty);
        final persisted = <String, dynamic>{...created};
        fakeRepo.patchedDraftPayloads.forEach(persisted.addAll);
        expect(persisted['subtotal_paise'], equals(40000));
        final items = persisted['items'] as List<Map<String, Object>>;
        expect(items.length, equals(2));
        expect(items[0]['name'], equals('Masala Dosa #1'));
        expect(items[1]['name'], equals('Masala Dosa #2'));
        expect(persisted['tax_paise'], equals(4800));
        expect(persisted['service_charge_paise'], equals(2000));
        expect(persisted['discount_paise'], equals(1000));
        expect(persisted['round_off_paise'], equals(-50));
        expect(persisted['total_paise'], equals(45750));
        await tester.drag(find.byType(ListView), const Offset(0, 900));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.foodBillDraftSavedPill), findsOneWidget);
        expect(
          find.text(AppStrings.foodBillContinueToSplitCTA),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'camera scan auto-fills saved draft and edits auto-save via partial PATCH on unfocus',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession)
          ..parseResultOverride = const ParseReceiptResult(
            session: sampleParsedSession,
            detectedGstBps: 500,
            parsedItems: [
              ParsedGroupItemModel(
                name: 'Butter Chicken',
                quantity: 1,
                unitPricePaise: 45000,
                lineTotalPaise: 45000,
              ),
              ParsedGroupItemModel(
                name: 'Garlic Naan',
                quantity: 2,
                unitPricePaise: 8000,
                lineTotalPaise: 16000,
              ),
            ],
          );

        final captureService = ReceiptCaptureService(
          scanPagesDelegate: (_) async => ['/tmp/scan1.jpg'],
          compressImageDelegate: (_) async => validJpeg,
          cleanCacheDelegate: () async {},
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: FoodBillFormScreen(
                args: const FoodBillRouteArgs(
                  mode: FoodBillEntryMode.cameraScan,
                ),
                captureService: captureService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.foodBillDraftSavedPill), findsOneWidget);
        expect(
          find.text(AppStrings.foodBillContinueToSplitCTA),
          findsOneWidget,
        );
        expect(find.text('Paragon Restaurant #INV-482'), findsOneWidget);
        expect(find.text('Butter Chicken'), findsOneWidget);
        expect(find.text('Garlic Naan'), findsOneWidget);
        expect(find.text('₹650.00'), findsWidgets);

        // Focus and blur title WITHOUT changing it -> 0 PATCH requests
        final titleField = find.byKey(const ValueKey('food_bill_title_field'));
        await tester.tap(titleField);
        await tester.pump();
        await tester.tap(find.text(AppStrings.foodBillNameLabel));
        await tester.pumpAndSettle();
        expect(fakeRepo.patchedDraftPayloads, isEmpty);

        // Edit title and blur -> partial PATCH with ONLY title + expected_revision
        await tester.enterText(titleField, 'Paragon Calicut #INV-482');
        await tester.tap(find.text(AppStrings.foodBillNameLabel));
        await tester.pumpAndSettle();
        expect(fakeRepo.patchedDraftPayloads.length, equals(1));
        expect(
          fakeRepo.patchedDraftPayloads[0],
          equals({'title': 'Paragon Calicut #INV-482', 'expected_revision': 0}),
        );

        // Scroll to the Bill Metadata card at the end of the page
        await tester.drag(find.byType(ListView), const Offset(0, -900));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.foodBillMetadataHeader), findsOneWidget);
        expect(find.text('32AABCP1234A1Z5'), findsOneWidget);
        expect(find.text('UPI'), findsOneWidget);

        // Edit metadata value and blur -> partial PATCH with ONLY bill_metadata + expected_revision
        await tester.enterText(
          find.byKey(const ValueKey('meta_val_meta_2')),
          'Card',
        );
        await tester.tap(find.text(AppStrings.foodBillMetadataHeader));
        await tester.pumpAndSettle();

        expect(fakeRepo.patchedDraftPayloads.length, equals(2));
        expect(
          fakeRepo.patchedDraftPayloads[1],
          equals({
            'bill_metadata': {
              'Invoice No': 'INV-482',
              'GSTIN': '32AABCP1234A1Z5',
              'Payment Method': 'Card',
            },
            'expected_revision': 1,
          }),
        );
        await tester.drag(find.byType(ListView), const Offset(0, 900));
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.foodBillDraftSavedPill), findsOneWidget);
        expect(
          find.text(AppStrings.foodBillContinueToSplitCTA),
          findsOneWidget,
        );
      },
    );

    testWidgets('shows graceful manual fallback when AI parsing fails', (
      tester,
    ) async {
      final fakeRepo = FakeSessionRepository(session: sampleParsedSession)
        ..parseError = const Failure(
          code: 'parse_failed',
          message: 'Parser temporarily down.',
        );

      final captureService = ReceiptCaptureService(
        pickPdfDelegate: () async => ReceiptDocumentFile(
          bytes: Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]),
          filename: 'dinner.pdf',
          mimeType: 'application/pdf',
          sizeInBytes: 6,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            sessionRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: FoodBillFormScreen(
              args: const FoodBillRouteArgs(mode: FoodBillEntryMode.pdfImport),
              captureService: captureService,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.scanningErrorTitle), findsOneWidget);
      expect(find.textContaining('Parser temporarily down.'), findsOneWidget);

      await tester.tap(find.text(AppStrings.scanningManualFallback));
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.foodBillContinueToSplitCTA), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
      'toggling adjustments with disableAnimations true throws no exception',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('toggle_service_charge')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('service_charge_field')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Item removed snackbar auto-dismisses and tapping outside unfocuses input',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Focus title input, then tap outside on empty area -> unfocuses
        final titleField = find.byKey(const ValueKey('food_bill_title_field'));
        await tester.tap(titleField);
        await tester.pump();
        expect(FocusManager.instance.primaryFocus?.hasFocus, isTrue);

        await tester.tap(find.text(AppStrings.foodBillNameLabel));
        await tester.pump();
        expect(
          FocusManager.instance.primaryFocus?.context?.widget is EditableText,
          isFalse,
        );

        // Add second item, then delete it -> shows "Item removed." and auto-dismisses
        await tester.tap(find.byKey(const ValueKey('food_bill_add_dish_btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('dish_delete_item_1')));
        await tester.pumpAndSettle();

        expect(find.text('Item removed.'), findsOneWidget);
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
        expect(find.text('Item removed.'), findsNothing);
      },
    );

    testWidgets('adding custom metadata in manual mode sends bill_metadata', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(430, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = FakeSessionRepository(session: sampleParsedSession);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            secureStorageServiceProvider.overrideWithValue(
              secureStorageService,
            ),
            sessionRepositoryProvider.overrideWithValue(fakeRepo),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const FoodBillFormScreen(
              args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('food_bill_title_field')),
        'Cafe Blossom',
      );
      await tester.enterText(
        find.byKey(const ValueKey('dish_name_item_0')),
        'Cold Coffee',
      );
      await enterAmountViaCalculator(
        tester,
        find.byKey(const ValueKey('dish_price_item_0')),
        '150.00',
      );

      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();
      final addMetaBtn = find.byKey(const ValueKey('metadata_add_btn'));
      await tester.tap(addMetaBtn);
      await tester.pumpAndSettle();

      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('meta_key_meta_0')),
        'Table No',
      );
      await tester.enterText(
        find.byKey(const ValueKey('meta_val_meta_0')),
        'T-7',
      );
      await tester.tap(find.text(AppStrings.foodBillMetadataHeader));
      await tester.pumpAndSettle();

      // Draft auto-created before metadata was added, then metadata saved via partial PATCH.
      expect(fakeRepo.createdDraftPayloads.length, equals(1));
      expect(
        fakeRepo.lastPatchedDraftPayload?['bill_metadata'],
        equals({'Table No': 'T-7'}),
      );
    });

    testWidgets(
      'custom GST shows separate CGST and SGST inputs, auto-sums, and guards > 100%',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'Bistro 101',
        );
        await tester.enterText(
          find.byKey(const ValueKey('dish_name_item_0')),
          'Pasta',
        );
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('dish_price_item_0')),
          '1000.00',
        );
        await tester.pumpAndSettle();

        // Switch from default 5% slab to Custom % -> pre-fills 2.5% + 2.5%
        await tester.tap(find.byKey(const ValueKey('gst_mode_custom')));
        await tester.pumpAndSettle();

        final cgstField = find.byKey(const ValueKey('gst_custom_cgst_field'));
        final sgstField = find.byKey(const ValueKey('gst_custom_sgst_field'));
        expect(cgstField, findsOneWidget);
        expect(sgstField, findsOneWidget);
        expect(
          tester.widget<TextFormField>(cgstField).controller?.text,
          equals('2.5'),
        );
        expect(
          tester.widget<TextFormField>(sgstField).controller?.text,
          equals('2.5'),
        );
        expect(find.text('Total GST = 5%'), findsOneWidget);
        expect(find.text('₹50.00'), findsWidgets);

        // Exceeding 100% shows guard error and blocks save
        await tester.enterText(cgstField, '55');
        await tester.enterText(sgstField, '50');
        await tester.pumpAndSettle();

        expect(find.text('Total GST cannot exceed 100%'), findsOneWidget);
        expect(find.text('GST (105%)'), findsOneWidget);

        final patchCountBeforeInvalid = fakeRepo.patchedDraftPayloads.length;
        await tester.tap(find.byKey(const ValueKey('food_bill_primary_cta')));
        await tester.pumpAndSettle();
        expect(
          fakeRepo.patchedDraftPayloads.length,
          equals(patchCountBeforeInvalid),
        );

        await tester.drag(find.byType(ListView), const Offset(0, -600));
        await tester.pumpAndSettle();
        expect(find.text('Total GST cannot exceed 100%.'), findsOneWidget);

        // Scroll back to GST inputs for asymmetric valid split: 9% CGST + 0% SGST = 9% (₹90.00)
        await tester.drag(find.byType(ListView), const Offset(0, 600));
        await tester.pumpAndSettle();
        await tester.enterText(cgstField, '9');
        await tester.enterText(sgstField, '0');
        await tester.pumpAndSettle();

        expect(find.text('Total GST = 9%'), findsOneWidget);
        expect(find.text('₹90.00'), findsWidgets);
        expect(find.text('₹1,090.00'), findsWidgets);

        await tester.tap(find.text(AppStrings.foodBillSummaryHeader));
        await tester.pumpAndSettle();

        expect(
          fakeRepo.patchedDraftPayloads.length,
          greaterThan(patchCountBeforeInvalid),
        );
        final lastPatch = fakeRepo.lastPatchedDraftPayload!;
        expect(lastPatch['tax_paise'], equals(9000));
        expect(lastPatch['total_paise'], equals(109000));
      },
    );

    testWidgets(
      'custom metadata fields stack vertically with no overflow at 360px width',
      (tester) async {
        tester.view.physicalSize = const Size(360, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.drag(find.byType(ListView), const Offset(0, -700));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('metadata_add_btn')));
        await tester.pumpAndSettle();

        await tester.drag(find.byType(ListView), const Offset(0, -300));
        await tester.pumpAndSettle();

        final keyField = find.byKey(const ValueKey('meta_key_meta_0'));
        final valField = find.byKey(const ValueKey('meta_val_meta_0'));
        expect(keyField, findsOneWidget);
        expect(valField, findsOneWidget);

        final keyRect = tester.getRect(keyField);
        final valRect = tester.getRect(valField);
        // Stacked vertically: value field starts below key field and gets generous width
        expect(valRect.top, greaterThanOrEqualTo(keyRect.bottom));
        expect(keyRect.width, greaterThanOrEqualTo(200));
        expect(valRect.width, greaterThanOrEqualTo(200));
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'rapid quantity taps coalesce into a single debounced PATCH request',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession)
          ..parseResultOverride = const ParseReceiptResult(
            session: sampleParsedSession,
            detectedGstBps: 500,
            parsedItems: [
              ParsedGroupItemModel(
                name: 'Butter Chicken',
                quantity: 1,
                unitPricePaise: 45000,
                lineTotalPaise: 45000,
              ),
              ParsedGroupItemModel(
                name: 'Garlic Naan',
                quantity: 2,
                unitPricePaise: 8000,
                lineTotalPaise: 16000,
              ),
            ],
          );

        final captureService = ReceiptCaptureService(
          scanPagesDelegate: (_) async => ['/tmp/scan1.jpg'],
          compressImageDelegate: (_) async => validJpeg,
          cleanCacheDelegate: () async {},
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: FoodBillFormScreen(
                args: const FoodBillRouteArgs(
                  mode: FoodBillEntryMode.cameraScan,
                ),
                captureService: captureService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final incBtn = find.byKey(const ValueKey('qty_inc_item_1'));
        await tester.tap(incBtn);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(incBtn);
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tap(incBtn);
        await tester.pump(const Duration(milliseconds: 100));

        // Still inside debounce window -> no request sent yet
        expect(fakeRepo.patchedDraftPayloads, isEmpty);

        // Wait past 320ms debounce -> exactly 1 PATCH with final qty (5)
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(fakeRepo.patchedDraftPayloads.length, equals(1));
        final patch = fakeRepo.patchedDraftPayloads.single;
        final items = patch['items'] as List<Map<String, Object>>;
        expect(items.length, equals(6)); // 1 Butter Chicken + 5 Garlic Naan
        expect(patch['subtotal_paise'], equals(85000));
        expect(patch['tax_paise'], equals(4250));
        expect(patch['total_paise'], equals(90200));
        expect(patch['expected_revision'], equals(0));
      },
    );

    testWidgets(
      'single-flight queue serializes overlapping edits and shows top saving bar',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final firstPatchCompleter = Completer<SessionModel>();
        final secondPatchCompleter = Completer<SessionModel>();
        var callCount = 0;

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession)
          ..parseResultOverride = const ParseReceiptResult(
            session: sampleParsedSession,
            detectedGstBps: 500,
            parsedItems: [
              ParsedGroupItemModel(
                name: 'Butter Chicken',
                quantity: 1,
                unitPricePaise: 45000,
                lineTotalPaise: 45000,
              ),
              ParsedGroupItemModel(
                name: 'Garlic Naan',
                quantity: 2,
                unitPricePaise: 8000,
                lineTotalPaise: 16000,
              ),
            ],
          )
          ..onPatchDraft = (sessionId, patch) {
            callCount++;
            if (callCount == 1) {
              return firstPatchCompleter.future;
            }
            return secondPatchCompleter.future;
          };

        final captureService = ReceiptCaptureService(
          scanPagesDelegate: (_) async => ['/tmp/scan1.jpg'],
          compressImageDelegate: (_) async => validJpeg,
          cleanCacheDelegate: () async {},
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: FoodBillFormScreen(
                args: const FoodBillRouteArgs(
                  mode: FoodBillEntryMode.cameraScan,
                ),
                captureService: captureService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Request 1: edit title and blur
        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'Paragon Express #INV-482',
        );
        await tester.tap(find.text(AppStrings.foodBillNameLabel));
        await tester.pump();

        expect(
          find.byKey(const ValueKey('food_bill_saving_bar')),
          findsOneWidget,
        );
        expect(find.text(AppStrings.foodBillSavingPill), findsOneWidget);
        expect(fakeRepo.patchedDraftPayloads.length, equals(1));
        expect(
          fakeRepo.patchedDraftPayloads[0],
          equals({'title': 'Paragon Express #INV-482', 'expected_revision': 0}),
        );

        // While Request 1 is in flight, tap 12% GST slab and wait past debounce
        await tester.tap(find.byKey(const ValueKey('gst_slab_1200')));
        await tester.pump(const Duration(milliseconds: 400));

        // Request 2 must NOT start until Request 1 finishes
        expect(fakeRepo.patchedDraftPayloads.length, equals(1));

        // Complete Request 1 -> Request 2 starts automatically with revision 1 and ONLY tax delta
        firstPatchCompleter.complete(
          sampleParsedSession.copyWith(
            title: 'Paragon Express #INV-482',
            revision: 1,
          ),
        );
        await tester.pump();
        await tester.pump();

        expect(fakeRepo.patchedDraftPayloads.length, equals(2));
        expect(fakeRepo.patchedDraftPayloads[1].containsKey('title'), isFalse);
        expect(
          fakeRepo.patchedDraftPayloads[1]['expected_revision'],
          equals(1),
        );
        expect(fakeRepo.patchedDraftPayloads[1]['tax_paise'], equals(7320));
        expect(
          find.byKey(const ValueKey('food_bill_saving_bar')),
          findsOneWidget,
        );

        // Complete Request 2 -> saving bar disappears and Draft saved pill returns
        secondPatchCompleter.complete(
          sampleParsedSession.copyWith(
            title: 'Paragon Express #INV-482',
            taxPaise: 7320,
            totalPaise: 69270,
            revision: 2,
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('food_bill_saving_bar')),
          findsNothing,
        );
        expect(find.text(AppStrings.foodBillDraftSavedPill), findsOneWidget);
      },
    );

    testWidgets(
      'revision conflict shows reload banner without clobbering user input',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession)
          ..parseResultOverride = const ParseReceiptResult(
            session: sampleParsedSession,
            detectedGstBps: 500,
          )
          ..onPatchDraft = (_, _) async {
            throw const Failure(
              code: 'revision_conflict',
              message: 'Draft was updated elsewhere.',
            );
          };

        final captureService = ReceiptCaptureService(
          scanPagesDelegate: (_) async => ['/tmp/scan1.jpg'],
          compressImageDelegate: (_) async => validJpeg,
          cleanCacheDelegate: () async {},
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: FoodBillFormScreen(
                args: const FoodBillRouteArgs(
                  mode: FoodBillEntryMode.cameraScan,
                ),
                captureService: captureService,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final titleField = find.byKey(const ValueKey('food_bill_title_field'));
        await tester.enterText(titleField, 'Local Edit Title');
        await tester.tap(find.text(AppStrings.foodBillNameLabel));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('food_bill_sync_error_banner')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('food_bill_sync_reload_btn')),
          findsOneWidget,
        );
        expect(find.text(AppStrings.foodBillConflictError), findsOneWidget);
        expect(
          tester.widget<TextFormField>(titleField).controller?.text,
          equals('Local Edit Title'),
        );
      },
    );

    testWidgets(
      'manual mode auto-creates draft once on valid blur and patches subsequent edits',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(
          session: sampleParsedSession.copyWith(
            id: 'sess-manual-1',
            revision: 0,
          ),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'Saravana Bhavan',
        );
        await tester.enterText(
          find.byKey(const ValueKey('dish_name_item_0')),
          'Idli Vada',
        );
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('dish_price_item_0')),
          '120.00',
        );
        await tester.tap(find.text(AppStrings.foodBillSummaryHeader));
        await tester.pumpAndSettle();

        expect(fakeRepo.createdDraftPayloads.length, equals(1));
        expect(fakeRepo.patchedDraftPayloads, isEmpty);

        // Subsequent edit uses PATCH, never duplicate POST
        await tester.drag(find.byType(ListView), const Offset(0, 600));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'Saravana Bhavan Anna Nagar',
        );
        await tester.tap(find.text(AppStrings.foodBillSummaryHeader));
        await tester.pumpAndSettle();

        expect(fakeRepo.createdDraftPayloads.length, equals(1));
        expect(fakeRepo.patchedDraftPayloads.length, equals(1));
        expect(
          fakeRepo.patchedDraftPayloads[0],
          equals({
            'title': 'Saravana Bhavan Anna Nagar',
            'expected_revision': 0,
          }),
        );
        expect(
          find.text(AppStrings.foodBillContinueToSplitCTA),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'red circular delete button fits at 360px, supports cancel, and deletes on confirm',
      (tester) async {
        tester.view.physicalSize = const Size(360, 1000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository(session: sampleParsedSession);
        var didPop = false;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (context) => Scaffold(
                  body: ElevatedButton(
                    key: const ValueKey('open_form'),
                    onPressed: () async {
                      await Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const FoodBillFormScreen(
                            args: FoodBillRouteArgs(
                              mode: FoodBillEntryMode.manual,
                              initialSession: sampleParsedSession,
                            ),
                          ),
                        ),
                      );
                      didPop = true;
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open_form')));
        await tester.pumpAndSettle();

        final deleteBtn = find.byKey(const ValueKey('food_bill_delete_btn'));
        expect(deleteBtn, findsOneWidget);
        expect(tester.takeException(), isNull);

        // Cancel keeps the draft intact
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        expect(find.text(AppStrings.foodBillDeleteTitle), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('food_bill_cancel_delete_btn')),
        );
        await tester.pumpAndSettle();
        expect(fakeRepo.deletedSessionIds, isEmpty);
        expect(didPop, isFalse);

        // Confirm deletes via repository and pops screen
        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('food_bill_confirm_delete_btn')),
        );
        await tester.pumpAndSettle();

        expect(fakeRepo.deletedSessionIds, equals([sampleParsedSession.id]));
        expect(didPop, isTrue);
      },
    );

    testWidgets(
      'validation errors clear immediately as the user types without re-submitting',
      (tester) async {
        tester.view.physicalSize = const Size(430, 1400);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text(AppStrings.foodBillContinueToSplitCTA));
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.foodBillNameRequired), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'Paragon Bistro',
        );
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.foodBillNameRequired), findsNothing);
      },
    );

    testWidgets(
      'enabled extras validate amounts, clear errors on valid input, and skip validation when turned off',
      (tester) async {
        tester.view.physicalSize = const Size(430, 2200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeRepo = FakeSessionRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: const FoodBillFormScreen(
                args: FoodBillRouteArgs(mode: FoodBillEntryMode.manual),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'Paragon Bistro',
        );
        await tester.enterText(
          find.byKey(const ValueKey('dish_name_item_0')),
          'Biryani',
        );
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('dish_price_item_0')),
          '200.00',
        );

        // Toggle Service Charge, Discount, and Round Off ON with empty fields
        await tester.tap(find.byKey(const ValueKey('toggle_service_charge')));
        await tester.tap(find.byKey(const ValueKey('toggle_discount')));
        await tester.tap(find.byKey(const ValueKey('toggle_round_off')));
        await tester.pumpAndSettle();

        await tester.tap(find.text(AppStrings.foodBillContinueToSplitCTA));
        await tester.pumpAndSettle();

        expect(find.text('Enter service charge amount'), findsOneWidget);
        expect(find.text('Enter discount amount'), findsOneWidget);
        expect(find.text('Enter round off amount'), findsOneWidget);
        // Draft was already auto-created when valid unit price was applied via
        // calculator; invalid extras must NOT trigger a PATCH.
        expect(fakeRepo.patchedDraftPayloads, isEmpty);

        // Typing valid values clears the errors immediately
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('service_charge_field')),
          '20.00',
        );
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('discount_field')),
          '250.00',
        );
        await enterAmountViaCalculator(
          tester,
          find.byKey(const ValueKey('round_off_field')),
          '0.50',
        );
        await tester.pumpAndSettle();

        expect(find.text('Enter service charge amount'), findsNothing);
        expect(find.text('Enter round off amount'), findsNothing);
        expect(
          find.text('Discount cannot equal or exceed the bill'),
          findsOneWidget,
        );

        // Toggle Discount OFF — its validation error should disappear immediately
        await tester.tap(find.byKey(const ValueKey('toggle_discount')));
        await tester.pumpAndSettle();

        expect(
          find.text('Discount cannot equal or exceed the bill'),
          findsNothing,
        );
      },
    );

    testWidgets(
      'empty manual form pops immediately without discard dialog and hides delete button',
      (tester) async {
        var didPop = false;
        final fakeRepo = FakeSessionRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      key: const ValueKey('open_empty_food'),
                      onPressed: () async {
                        await Navigator.of(ctx).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => const FoodBillFormScreen(
                              args: FoodBillRouteArgs(
                                mode: FoodBillEntryMode.manual,
                              ),
                            ),
                          ),
                        );
                        didPop = true;
                      },
                      child: const Text('Open Empty'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open_empty_food')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('food_bill_delete_btn')),
          findsNothing,
        );

        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.foodBillDiscardTitle), findsNothing);
        expect(didPop, isTrue);
      },
    );

    testWidgets(
      'dirty unsaved manual form asks discard confirmation with SpliqoDialog without button icons',
      (tester) async {
        final fakeRepo = FakeSessionRepository();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureStorageServiceProvider.overrideWithValue(
                secureStorageService,
              ),
              sessionRepositoryProvider.overrideWithValue(fakeRepo),
            ],
            child: MaterialApp(
              theme: AppTheme.lightTheme,
              home: Builder(
                builder: (ctx) => Scaffold(
                  body: Center(
                    child: ElevatedButton(
                      key: const ValueKey('open_dirty_food'),
                      onPressed: () => Navigator.of(ctx).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => const FoodBillFormScreen(
                            args: FoodBillRouteArgs(
                              mode: FoodBillEntryMode.manual,
                            ),
                          ),
                        ),
                      ),
                      child: const Text('Open Dirty'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open_dirty_food')));
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('food_bill_title_field')),
          'Dinner Club',
        );
        await tester.pump();

        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();

        expect(find.text(AppStrings.foodBillDiscardTitle), findsOneWidget);
        expect(find.text(AppStrings.foodBillDiscardCTA), findsOneWidget);
        expect(find.text(AppStrings.foodBillKeepEditingCTA), findsOneWidget);
      },
    );
  });
}
