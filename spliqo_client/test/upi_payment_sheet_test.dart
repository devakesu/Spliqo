import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/core/utils/payment_assist_service.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/presentation/widgets/upi_payment_sheet.dart';

class _FakePaymentAssistService extends PaymentAssistService {
  new() : super(secureStorage: SecureStorageService());

  List<InstalledUpiApp> apps = const [
    InstalledUpiApp(id: 'com.google.android.apps.nbu.paisa.user', name: 'GPay'),
    InstalledUpiApp(id: 'com.phonepe.app', name: 'PhonePe'),
  ];

  final List<String> launchedAppIds = [];
  final List<Map<String, String>> postedNotifications = [];
  final List<String> cancelledSessionIds = [];

  @override
  Future<List<InstalledUpiApp>> getInstalledUpiApps() async => apps;

  @override
  Future<bool> launchUpiApp(String appId) async {
    launchedAppIds.add(appId);
    return true;
  }

  @override
  Future<bool> showPaymentNotification({
    required String sessionId,
    required String headerLabel,
    required String formattedAmount,
    required String subtitle,
  }) async {
    postedNotifications.add({
      'sessionId': sessionId,
      'headerLabel': headerLabel,
      'formattedAmount': formattedAmount,
      'subtitle': subtitle,
    });
    return true;
  }

  @override
  Future<void> cancelForSession(String sessionId) async {
    cancelledSessionIds.add(sessionId);
  }
}

void main() {
  const sessionId = '12345678-1111-2222-3333-444455556666';

  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            return null;
          }
          return null;
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  group('UpiPaymentSheet Tests', () {
    testWidgets(
      'payToHost shows single UPI ID, apps, fires private notification, and notifies host',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeAssist = _FakePaymentAssistService();
        var markPaidCalled = false;

        const intent = PaymentIntentModel(
          payoutMethodType: PayoutMethodType.upiId,
          payoutMethodValue: 'host1@okaxis',
          amountPaise: 42650,
          formattedAmount: '426.50',
          payeeName: 'Alice Host',
          referenceCode: 'SPL-123456',
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentAssistServiceProvider.overrideWithValue(fakeAssist),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Scaffold(
                body: UpiPaymentSheet(
                  sessionId: sessionId,
                  mode: UpiPaymentSheetMode.payToHost,
                  amountPaise: 42650,
                  referenceCode: 'SPL-123456',
                  payeeName: 'Alice Host',
                  intent: intent,
                  onMarkPaid: () async {
                    markPaidCalled = true;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pay to Alice Host'), findsOneWidget);
        expect(find.text('₹426.50'), findsOneWidget);
        expect(find.text('REF SPL-123456'), findsOneWidget);
        expect(find.text('HOST UPI ID'), findsOneWidget);
        expect(find.text('host1@okaxis'), findsOneWidget);
        expect(find.text('HOST UPI MOBILE NUMBER'), findsNothing);
        expect(find.text('GPay'), findsOneWidget);
        expect(find.text('PhonePe'), findsOneWidget);

        // Tap GPay -> posts private pinned notification + launches app home screen
        await tester.ensureVisible(find.text('GPay'));
        await tester.tap(find.text('GPay'));
        await tester.pumpAndSettle();

        expect(
          fakeAssist.launchedAppIds,
          equals(['com.google.android.apps.nbu.paisa.user']),
        );
        expect(fakeAssist.postedNotifications, hasLength(1));
        final notif = fakeAssist.postedNotifications.single;
        expect(notif['formattedAmount'], '₹426.50');
        expect(notif['headerLabel'], contains('REF SPL-123456'));
        // SECURITY: raw UPI ID MUST NEVER appear in notification text.
        expect(notif.values.join(' '), isNot(contains('host1@okaxis')));

        // Tap confirmation button -> confirmation dialog -> Notify Host
        await tester.tap(find.text("I've Paid Host · Notify Host"));
        await tester.pumpAndSettle();
        expect(find.text('Notify host you paid?'), findsOneWidget);

        await tester.tap(find.text('Notify Host'));
        await tester.pumpAndSettle();
        expect(markPaidCalled, isTrue);
      },
    );

    testWidgets(
      'payToHost shows single UPI mobile number when host chose phone',
      (tester) async {
        final fakeAssist = _FakePaymentAssistService();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentAssistServiceProvider.overrideWithValue(fakeAssist),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Scaffold(
                body: UpiPaymentSheet(
                  sessionId: sessionId,
                  mode: UpiPaymentSheetMode.payToHost,
                  amountPaise: 20000,
                  referenceCode: 'SPL-123456',
                  payeeName: 'Alice Host',
                  intent: const PaymentIntentModel(
                    payoutMethodType: PayoutMethodType.upiPhone,
                    payoutMethodValue: '9876543210',
                    amountPaise: 20000,
                    formattedAmount: '200.00',
                    payeeName: 'Alice Host',
                    referenceCode: 'SPL-123456',
                  ),
                  onMarkPaid: () async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('HOST UPI MOBILE NUMBER'), findsOneWidget);
        expect(find.text('9876543210'), findsOneWidget);
        expect(find.text('HOST UPI ID'), findsNothing);
      },
    );

    testWidgets(
      'payRestaurant shows exact amount, apps, restaurant notification, and confirmation dialog',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final fakeAssist = _FakePaymentAssistService();
        var markPaidCalled = false;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentAssistServiceProvider.overrideWithValue(fakeAssist),
            ],
            child: MaterialApp(
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: child!,
              ),
              home: Scaffold(
                body: UpiPaymentSheet(
                  sessionId: sessionId,
                  mode: UpiPaymentSheetMode.payRestaurant,
                  amountPaise: 30000,
                  referenceCode: 'SPL-123456',
                  payeeName: 'Alice Host',
                  onMarkPaid: () async {
                    markPaidCalled = true;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Pay Restaurant Directly'), findsOneWidget);
        expect(find.text('₹300.00'), findsOneWidget);

        await tester.tap(find.text('PhonePe'));
        await tester.pumpAndSettle();
        expect(fakeAssist.launchedAppIds, equals(['com.phonepe.app']));
        expect(
          fakeAssist.postedNotifications.single['headerLabel'],
          contains('PAY RESTAURANT'),
        );

        await tester.tap(find.text("I've Paid the Restaurant · Notify Host"));
        await tester.pumpAndSettle();
        expect(find.text('Confirm restaurant payment?'), findsOneWidget);

        await tester.tap(find.text('Notify Host'));
        await tester.pumpAndSettle();
        expect(markPaidCalled, isTrue);
      },
    );

    testWidgets(
      'payToHost shows friendly message when host has not configured payout details',
      (tester) async {
        final fakeAssist = _FakePaymentAssistService()..apps = const [];

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              paymentAssistServiceProvider.overrideWithValue(fakeAssist),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: UpiPaymentSheet(
                  sessionId: sessionId,
                  mode: UpiPaymentSheetMode.payToHost,
                  amountPaise: 15000,
                  referenceCode: 'SPL-123456',
                  payeeName: 'Alice Host',
                  intent: const PaymentIntentModel(
                    amountPaise: 15000,
                    formattedAmount: '150.00',
                    payeeName: 'Alice Host',
                    referenceCode: 'SPL-123456',
                  ),
                  onMarkPaid: () async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining("hasn't added a UPI ID or mobile number"),
          findsOneWidget,
        );
      },
    );
  });
}
