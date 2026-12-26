import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/domain/models/payment_intent.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/presentation/widgets/select_payout_method_sheet.dart';
import 'package:spliqo/state/payout_profile_provider.dart';

class _FakePayoutProfileNotifier extends PayoutProfileNotifier {
  new(this._profile);

  final PayoutProfileModel _profile;

  @override
  PayoutProfileState build() => PayoutProfileState(profile: _profile);

  @override
  Future<PayoutProfileModel?> loadProfile() async => _profile;
}

void main() {
  group('SelectPayoutMethodSheet Tests', () {
    testWidgets('shows saved methods and submits selected UPI mobile', (
      tester,
    ) async {
      PayoutMethodType? submittedType;
      String? submittedValue;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            payoutProfileProvider.overrideWith(
              () => _FakePayoutProfileNotifier(
                const PayoutProfileModel(
                  phoneNumber: '+919876543210',
                  upiIds: ['alice@okaxis', 'alice@ybl'],
                ),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SelectPayoutMethodSheet(
                onConfirm: ({required type, required value}) async {
                  submittedType = type;
                  submittedValue = value;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('alice@okaxis'), findsOneWidget);
      expect(find.text('alice@ybl'), findsOneWidget);
      expect(find.text('9876543210'), findsOneWidget);

      await tester.tap(find.text('9876543210'));
      await tester.pumpAndSettle();

      await tester.tap(
        find.byKey(const ValueKey('confirm_finalize_with_payout_btn')),
      );
      await tester.pumpAndSettle();

      expect(submittedType, PayoutMethodType.upiPhone);
      expect(submittedValue, '+919876543210');
    });

    testWidgets(
      'allows entering and validating a custom UPI ID when none saved',
      (tester) async {
        PayoutMethodType? submittedType;
        String? submittedValue;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              payoutProfileProvider.overrideWith(
                () => _FakePayoutProfileNotifier(
                  const PayoutProfileModel(upiIds: []),
                ),
              ),
            ],
            child: MaterialApp(
              home: Scaffold(
                body: SelectPayoutMethodSheet(
                  onConfirm: ({required type, required value}) async {
                    submittedType = type;
                    submittedValue = value;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Invalid VPA fails validation
        await tester.enterText(
          find.byKey(const ValueKey('custom_payout_field')),
          'not-a-upi',
        );
        await tester.tap(
          find.byKey(const ValueKey('confirm_finalize_with_payout_btn')),
        );
        await tester.pumpAndSettle();
        expect(submittedValue, isNull);
        expect(
          find.text('Enter a valid UPI ID (e.g. name@okaxis).'),
          findsOneWidget,
        );

        // Valid custom VPA submits normalized lowercase
        await tester.enterText(
          find.byKey(const ValueKey('custom_payout_field')),
          'NewHost@OkSBI',
        );
        await tester.tap(
          find.byKey(const ValueKey('confirm_finalize_with_payout_btn')),
        );
        await tester.pumpAndSettle();

        expect(submittedType, PayoutMethodType.upiId);
        expect(submittedValue, 'newhost@oksbi');
      },
    );

    testWidgets('allows toggling custom input to UPI Mobile', (tester) async {
      PayoutMethodType? submittedType;
      String? submittedValue;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            payoutProfileProvider.overrideWith(
              () => _FakePayoutProfileNotifier(
                const PayoutProfileModel(upiIds: ['saved@okaxis']),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SelectPayoutMethodSheet(
                onConfirm: ({required type, required value}) async {
                  submittedType = type;
                  submittedValue = value;
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Enter a new UPI ID or Mobile'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UPI Mobile'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byKey(const ValueKey('custom_payout_field')),
        '9988776655',
      );
      await tester.ensureVisible(
        find.byKey(const ValueKey('confirm_finalize_with_payout_btn')),
      );
      await tester.tap(
        find.byKey(const ValueKey('confirm_finalize_with_payout_btn')),
      );
      await tester.pumpAndSettle();

      expect(submittedType, PayoutMethodType.upiPhone);
      expect(submittedValue, '+919988776655');
    });
  });
}
