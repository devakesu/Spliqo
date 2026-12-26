import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/core/utils/receipt_image_service.dart';
import 'package:spliqo/core/utils/session_terminology.dart';
import 'package:spliqo/core/utils/spliqo_invite_link.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/data/repositories/subscription_repository.dart';
import 'package:spliqo/domain/models/payout_profile.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/screens/subscription_detail_screen.dart';
import 'package:spliqo/presentation/screens/subscription_form_screen.dart';
import 'package:spliqo/presentation/screens/subscription_variable_cycle_screen.dart';
import 'package:spliqo/presentation/screens/subscriptions_hub_screen.dart';
import 'package:spliqo/presentation/widgets/combined_overdue_sheet.dart';
import 'package:spliqo/presentation/widgets/join_subscription_sheet.dart';
import 'package:spliqo/presentation/widgets/participant_items_sheet.dart';
import 'package:spliqo/presentation/widgets/select_payout_method_sheet.dart';
import 'package:spliqo/presentation/widgets/split_category_grid.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/payout_profile_provider.dart';
import 'package:spliqo/state/session_providers.dart';
import 'package:spliqo/state/subscription_providers.dart';
import 'package:spliqo/state/subscription_realtime.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _FakePreviewSubscriptionRepo extends SubscriptionRepository {
  new() : super(apiClient: ApiClient(tokenProvider: () async => null));

  int previewCalls = 0;

  @override
  Future<SubscriptionInvitePreviewModel> previewTemplateInvite({
    required String inviteToken,
  }) async {
    previewCalls++;
    return const SubscriptionInvitePreviewModel(
      templateId: 'tpl-auto',
      title: 'Spotify Family',
      iconKey: 'music',
      mode: SubscriptionAmountMode.fixed,
      cadence: SubscriptionCadence.monthly,
      hostDisplayName: 'Alice',
      memberCount: 3,
      defaultAmountPaise: 17900,
    );
  }
}

class _FakePayoutProfileNotifier extends PayoutProfileNotifier {
  new(this._profile);

  final PayoutProfileModel _profile;

  @override
  PayoutProfileState build() => PayoutProfileState(profile: _profile);

  @override
  Future<PayoutProfileModel?> loadProfile() async => _profile;
}

class _StubSupabaseClient implements SupabaseClient {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubAuthNotifier extends AuthNotifier {
  new(this._state);

  final AppAuthState _state;

  @override
  AppAuthState build() => _state;
}

class _FakeVariableSessionRepo extends SessionRepository {
  new({this.templateId})
    : super(
        apiClient: ApiClient(tokenProvider: () async => null),
        supabaseClient: _StubSupabaseClient(),
      );

  final String? templateId;

  @override
  Future<SessionModel> fetchSession(String sessionId) async => SessionModel(
    id: sessionId,
    hostId: 'h1',
    title: 'Electricity (2027-02)',
    category: SessionCategory.subscription,
    templateId: templateId,
    currency: 'INR',
    subtotalPaise: 0,
    taxPaise: 0,
    serviceChargePaise: 0,
    discountPaise: 0,
    roundOffPaise: 0,
    totalPaise: 0,
    status: SessionStatus.draft,
    revision: 1,
  );

  @override
  Future<List<ParticipantModel>> fetchParticipants(String sessionId) async => [
    ParticipantModel(
      id: 'p1',
      sessionId: sessionId,
      userId: 'h1',
      role: ParticipantRole.host,
      displayName: 'Alice',
    ),
    ParticipantModel(
      id: 'p2',
      sessionId: sessionId,
      userId: 'u2',
      role: ParticipantRole.participant,
      displayName: 'Bob',
    ),
  ];
}

class _FakeParseBillSubscriptionRepo extends SubscriptionRepository {
  new({this.templateDetail})
    : super(apiClient: ApiClient(tokenProvider: () async => null));

  final TemplateDetailModel? templateDetail;
  String? lastMimeType;

  @override
  Future<TemplateDetailModel> fetchTemplateDetail(String templateId) async {
    if (templateDetail != null) {
      return templateDetail!;
    }
    throw UnimplementedError('No template detail configured');
  }

  @override
  Future<ParsedUtilityBillModel> parseUtilityBill({
    required String sessionId,
    required List<ReceiptDocumentFile> documents,
  }) async {
    lastMimeType = documents.first.mimeType;
    return const ParsedUtilityBillModel(
      providerName: 'KSEB Electricity',
      totalPaise: 195500,
      modelId: 'mock',
      billMetadata: {'Billing Period': 'Nov-Dec 2026'},
    );
  }
}

Widget _wrap(Widget child, {List<dynamic> overrides = const []}) {
  return ProviderScope(
    overrides: [
      subscriptionRealtimeEnabledProvider.overrideWithValue(false),
      ...overrides,
    ].cast(),
    child: MaterialApp(theme: AppTheme.lightTheme, home: child),
  );
}

void main() {
  testWidgets('SplitCategoryGrid fires onSubscriptionsTap', (tester) async {
    var tapped = false;
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: SplitCategoryGrid(onSubscriptionsTap: () => tapped = true),
        ),
      ),
    );
    await tester.tap(find.text('Subscriptions'));
    await tester.pump();
    expect(tapped, isTrue);
  });

  testWidgets('SubscriptionsHubScreen renders empty state cleanly', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        const SubscriptionsHubScreen(),
        overrides: [
          subscriptionsHubProvider.overrideWith(
            (_) async => const SubscriptionsHubModel(),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('No recurring splits yet'), findsOneWidget);
    expect(find.text('New Subscription'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
  });

  testWidgets(
    'SubscriptionsHubScreen renders overdue bundle, variable draft, pending & plans',
    (tester) async {
      final hub = SubscriptionsHubModel(
        templates: [
          RecurringTemplateModel(
            id: 't1',
            hostId: 'h1',
            title: 'Netflix 4K',
            iconKey: 'streaming',
            mode: SubscriptionAmountMode.fixed,
            splitRule: SubscriptionSplitRule.equal,
            defaultAmountPaise: 64900,
            cadence: SubscriptionCadence.monthly,
            billingDay: 1,
            nextRunDate: DateTime.utc(2027),
            isActive: true,
            isHost: true,
            activeMemberCount: 3,
            unpaidCyclesCount: 2,
          ),
        ],
        overdueByHost: const [
          OverdueHostBundle(
            hostId: 'h1',
            hostDisplayName: 'Alice',
            totalAmountPaise: 39800,
            cycles: [
              OverdueCycleItem(
                sessionId: 's1',
                templateTitle: 'Netflix 4K',
                cycleKey: '2026-10',
                amountPaise: 19900,
                payStatus: 'unpaid',
              ),
              OverdueCycleItem(
                sessionId: 's2',
                templateTitle: 'Netflix 4K',
                cycleKey: '2026-11',
                amountPaise: 19900,
                payStatus: 'unpaid',
              ),
            ],
          ),
        ],
        pendingVariableDrafts: const [
          SubscriptionCycleSummary(
            sessionId: 's3',
            cycleKey: '2026-12',
            title: 'KSEB Electricity (2026-12)',
            status: 'draft',
            totalPaise: 0,
            hostId: 'h1',
            hostDisplayName: 'Alice',
          ),
        ],
        hostPendingByMember: const [
          HostPendingMemberBundle(
            memberUserId: 'm1',
            memberDisplayName: 'Bob',
            totalAmountPaise: 19900,
            cycles: [
              HostPendingCycleRef(
                sessionId: 's4',
                participantId: 'p1',
                templateTitle: 'WiFi',
                cycleKey: '2026-12',
                amountPaise: 19900,
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          const SubscriptionsHubScreen(),
          overrides: [subscriptionsHubProvider.overrideWith((_) async => hub)],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Owed to Alice'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsOneWidget);
      expect(find.text('Pay All Overdue (₹398.00)'), findsOneWidget);
      expect(find.text('KSEB Electricity (2026-12)'), findsOneWidget);
      expect(find.text('Confirm Paid'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Netflix 4K'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Netflix 4K'), findsOneWidget);
    },
  );

  testWidgets('CombinedOverdueSheet updates lump-sum total when toggling', (
    tester,
  ) async {
    const bundle = OverdueHostBundle(
      hostId: 'h1',
      hostDisplayName: 'Alice',
      totalAmountPaise: 39800,
      cycles: [
        OverdueCycleItem(
          sessionId: 's1',
          templateTitle: 'Netflix',
          cycleKey: '2026-10',
          amountPaise: 19900,
          payStatus: 'unpaid',
        ),
        OverdueCycleItem(
          sessionId: 's2',
          templateTitle: 'Netflix',
          cycleKey: '2026-11',
          amountPaise: 19900,
          payStatus: 'unpaid',
        ),
      ],
    );

    await tester.pumpWidget(
      _wrap(const Scaffold(body: CombinedOverdueSheet(bundle: bundle))),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pay ₹398.00 (2 cycles)'), findsOneWidget);

    await tester.tap(find.text('Cycle 2026-10'));
    await tester.pump();
    expect(find.text('Pay ₹199.00 (1 cycle)'), findsOneWidget);
  });

  testWidgets(
    'SubscriptionFormScreen shows Draft pill, removes Maid, has QR, enforces mandatory payout',
    (tester) async {
      await tester.pumpWidget(_wrap(const SubscriptionFormScreen()));
      await tester.pumpAndSettle();

      // Draft status pill is shown in header (never Fixed/Variable pill)
      expect(
        find.byKey(const ValueKey('subscription_status_pill_unsaved')),
        findsOneWidget,
      );
      expect(find.text('Maid / Help'), findsNothing);
      expect(find.text('Flat Rent'), findsOneWidget);

      await tester.tap(find.text('Flat Rent'));
      await tester.pump();
      expect(find.text('Flat Rent'), findsWidgets);
      // Always defaults to Equal even after tapping Flat Rent preset
      expect(find.text('1 member · Equal'), findsOneWidget);

      // QR invite button exists beside Contacts
      await tester.scrollUntilVisible(
        find.text('QR'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('QR'), findsOneWidget);
      expect(find.text('Contacts'), findsOneWidget);

      // Mandatory payout pill visible
      await tester.scrollUntilVisible(
        find.text('Required'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Required'), findsOneWidget);

      // Fill amount and try submitting without payout -> shows mandatory error
      await tester.scrollUntilVisible(
        find.widgetWithText(TextFormField, 'Amount per cycle (₹)'),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      final amountField = tester.widget<TextFormField>(
        find.widgetWithText(TextFormField, 'Amount per cycle (₹)'),
      );
      amountField.controller!.text = '1000';
      await tester.pump();

      await tester.tap(find.text('Create Subscription'));
      await tester.pump();
      await tester.scrollUntilVisible(
        find.text('Please choose a UPI ID or mobile number.'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        find.text('Please choose a UPI ID or mobile number.'),
        findsOneWidget,
      );
      expect(find.text('Add member name'), findsNothing);
    },
  );

  testWidgets(
    'SubscriptionFormScreen auto-selects saved Payout UPI and omits manual member input',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          const SubscriptionFormScreen(),
          overrides: [
            payoutProfileProvider.overrideWith(
              () => _FakePayoutProfileNotifier(
                const PayoutProfileModel(
                  phoneNumber: '+919876543210',
                  upiIds: ['alice@okaxis'],
                ),
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Add member name'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Payout UPI'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Payout UPI'), findsOneWidget);
      expect(find.text('alice@okaxis'), findsOneWidget);
      expect(find.text('Default Payout UPI'), findsNothing);
    },
  );

  testWidgets(
    'SelectPayoutMethodSheet autoSelectOnTap hides confirm button and selects on tap',
    (tester) async {
      String? pickedValue;
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: SelectPayoutMethodSheet(
              title: 'Payout UPI',
              confirmLabel: 'Save UPI',
              autoSelectOnTap: true,
              onConfirm: ({required type, required value}) async {
                pickedValue = value;
              },
            ),
          ),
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
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Save UPI'), findsNothing);
      await tester.tap(find.text('alice@ybl'));
      await tester.pumpAndSettle();
      expect(pickedValue, 'alice@ybl');
    },
  );

  testWidgets('SelectPayoutMethodSheet honors custom confirmLabel', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: SelectPayoutMethodSheet(
            title: 'Default Payout UPI',
            confirmLabel: 'Use This Payout Method',
            onConfirm: ({required type, required value}) async {},
          ),
        ),
        overrides: [
          payoutProfileProvider.overrideWith(
            () => _FakePayoutProfileNotifier(
              const PayoutProfileModel(
                phoneNumber: '+919876543210',
                upiIds: ['alice@okaxis'],
              ),
            ),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Default Payout UPI'), findsOneWidget);
    expect(find.text('Use This Payout Method'), findsOneWidget);
    expect(find.text('Finalise Bill & Generate Shares'), findsNothing);
  });

  test('SpliqoInviteLink builds and extracts subscription sub-join token', () {
    const token = 'AbCdEfGhIjKlMnOpQrStUvWxYz012345_-';
    final url = SpliqoInviteLink.buildSubscriptionDeepLink(token);
    expect(url, 'devakesu-spliqo://sub-join/$token');
    expect(SpliqoInviteLink.isSubscriptionJoinDeepLink(Uri.parse(url)), isTrue);
    expect(SpliqoInviteLink.extractSubscriptionToken(url), token);
    expect(SpliqoInviteLink.extractSubscriptionToken(token), token);
    expect(
      SpliqoInviteLink.extractSubscriptionToken(
        'devakesu-spliqo://join/ABC123',
      ),
      isNull,
    );
  });

  testWidgets(
    'JoinSubscriptionSheet renders Home-style scanner and paste link',
    (tester) async {
      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: JoinSubscriptionSheet(
              scannerBuilder: (_, _) => const ColoredBox(color: Colors.black),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Join a Subscription'), findsOneWidget);
      expect(find.text('or paste link'), findsOneWidget);
      expect(find.text('Join Subscription'), findsOneWidget);
    },
  );

  testWidgets(
    'SubscriptionDetailScreen displays active, paused members & cycles',
    (tester) async {
      final detail = TemplateDetailModel(
        template: RecurringTemplateModel(
          id: 't1',
          hostId: 'h1',
          title: 'Flat Rent',
          iconKey: 'rent',
          mode: SubscriptionAmountMode.fixed,
          splitRule: SubscriptionSplitRule.weight,
          defaultAmountPaise: 3000000,
          cadence: SubscriptionCadence.monthly,
          billingDay: 1,
          nextRunDate: DateTime.utc(2027),
          isActive: true,
          isHost: true,
          activeMemberCount: 2,
        ),
        members: const [
          RecurringMemberModel(
            id: 'm1',
            templateId: 't1',
            userId: 'h1',
            role: 'host',
            displayName: 'Alice',
            rule: SubscriptionSplitRule.weight,
            shareValue: 40,
            isActive: true,
          ),
          RecurringMemberModel(
            id: 'm3',
            templateId: 't1',
            userId: 'u3',
            role: 'participant',
            displayName: 'Bob',
            rule: SubscriptionSplitRule.weight,
            shareValue: 30,
            isActive: true,
          ),
          RecurringMemberModel(
            id: 'm2',
            templateId: 't1',
            userId: 'u2',
            role: 'participant',
            displayName: 'FormerRoomie',
            rule: SubscriptionSplitRule.weight,
            shareValue: 30,
            isActive: false,
          ),
        ],
        cycles: const [
          SubscriptionCycleSummary(
            sessionId: 's1',
            cycleKey: '2026-12',
            title: 'Flat Rent (2026-12)',
            status: 'finalized',
            totalPaise: 3000000,
            hostId: 'u2',
            hostDisplayName: 'Bob',
            isPayerOverridden: true,
            participantCount: 3,
            settledCount: 1,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          const SubscriptionDetailScreen(templateId: 't1'),
          overrides: [
            subscriptionTemplateDetailProvider('t1')
                .overrideWith((_) async => detail),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Flat Rent'), findsWidgets);
      expect(find.byTooltip('Invite QR'), findsOneWidget);
      expect(find.byTooltip('Edit'), findsOneWidget);
      expect(find.byTooltip('Pause'), findsOneWidget);
      expect(find.text('End Subscription'), findsOneWidget);
      expect(find.text('Weight 40'), findsOneWidget);
      expect(find.text('₹17,142.86'), findsOneWidget);
      expect(find.text('₹12,857.14'), findsOneWidget);
      expect(find.text('Past / Paused Members (1)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('2026-12'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('2026-12'), findsOneWidget);
      expect(find.textContaining('Payer: Bob'), findsOneWidget);
      expect(SessionCategory.subscription.isSubscription, isTrue);

      // Tapping Run Cycle Now asks for confirmation
      await tester.scrollUntilVisible(
        find.text('Run Cycle Now'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Run Cycle Now'));
      await tester.pumpAndSettle();
      expect(find.text('Run cycle now?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      // Tapping Pause icon asks for confirmation
      await tester.ensureVisible(find.byTooltip('Pause'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Pause'));
      await tester.pumpAndSettle();
      expect(find.text('Pause subscription?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'SubscriptionDetailScreen hides stale duplicate paused host rows',
    (tester) async {
      final detail = TemplateDetailModel(
        template: RecurringTemplateModel(
          id: 't2',
          hostId: 'h1',
          title: 'Netflix 4K',
          iconKey: 'streaming',
          mode: SubscriptionAmountMode.fixed,
          splitRule: SubscriptionSplitRule.equal,
          defaultAmountPaise: 49900,
          cadence: SubscriptionCadence.monthly,
          billingDay: 1,
          nextRunDate: DateTime.utc(2027),
          isActive: true,
          isHost: true,
          activeMemberCount: 1,
        ),
        members: const [
          RecurringMemberModel(
            id: 'm1',
            templateId: 't2',
            userId: 'h1',
            role: 'host',
            displayName: '@deva.kesu',
            rule: SubscriptionSplitRule.equal,
            shareValue: 1,
            isActive: true,
          ),
          RecurringMemberModel(
            id: 'dup1',
            templateId: 't2',
            userId: 'h1',
            role: 'host',
            displayName: '@deva.kesu',
            rule: SubscriptionSplitRule.equal,
            shareValue: 1,
            isActive: false,
          ),
          RecurringMemberModel(
            id: 'dup2',
            templateId: 't2',
            userId: 'h1',
            role: 'participant',
            displayName: '@deva.kesu',
            rule: SubscriptionSplitRule.equal,
            shareValue: 1,
            isActive: false,
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          const SubscriptionDetailScreen(templateId: 't2'),
          overrides: [
            subscriptionTemplateDetailProvider('t2')
                .overrideWith((_) async => detail),
          ],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Active Members (1)'), findsOneWidget);
      expect(find.textContaining('Past / Paused Members'), findsNothing);
      expect(
        find.text(
          'Add at least one other member via QR or Edit before running a cycle.',
        ),
        findsOneWidget,
      );
      final runBtn = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Run Cycle Now'),
      );
      expect(runBtn.onPressed, isNull);
    },
  );

  test(
    'SessionTerminology never leaks restaurant or food copy for subscriptions',
    () {
      const subTerms = SessionTerminology(SessionCategory.subscription);
      expect(subTerms.paidDirectBadge, 'Paid Provider');
      expect(subTerms.directPayeeLabel, 'Provider');
      expect(subTerms.directPayeeDetailedLower, 'provider');
      expect(subTerms.payDirectButtonLabel, 'Pay Directly to Provider');
      expect(subTerms.payDirectSheetTitle, 'Pay Provider Directly');
      expect(subTerms.inviteSubLabel, 'Subscription');
      expect(subTerms.unclaimedAdjTitle, 'Unassigned');
      expect(subTerms.hostAbsorbsTitle, 'Host Absorbs Unassigned');
      expect(
        subTerms.paidDirectBadge.toLowerCase(),
        isNot(contains('restaurant')),
      );
      expect(
        subTerms.paidDirectNotifyCta.toLowerCase(),
        isNot(contains('restaurant')),
      );
    },
  );

  test('SpliqoInviteLink extracts sub-join link from pasted share message', () {
    const token = 'ZyXwVuTsRqPoNmLkJiHgFeDcBa987654_-';
    const msg =
        'Alice invited you to join "Netflix 4K" on Spliqo!\nJoin here: devakesu-spliqo://sub-join/$token';
    expect(SpliqoInviteLink.extractSubscriptionTokenFromText(msg), token);
  });

  testWidgets('JoinSubscriptionSheet auto-verifies pasted link after pause', (
    tester,
  ) async {
    final fakeRepo = _FakePreviewSubscriptionRepo();
    await tester.pumpWidget(
      _wrap(
        Scaffold(
          body: JoinSubscriptionSheet(
            scannerBuilder: (_, _) => const ColoredBox(color: Colors.black),
          ),
        ),
        overrides: [subscriptionRepositoryProvider.overrideWithValue(fakeRepo)],
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextField),
      'devakesu-spliqo://sub-join/ValidSubscriptionInviteToken123456',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    expect(fakeRepo.previewCalls, 1);
    expect(find.text('Spotify Family'), findsOneWidget);
    expect(find.text('Join Subscription'), findsOneWidget);
  });

  testWidgets(
    'ParticipantItemsSheet hides Tax, Adj. & Rounding for subscriptions with 0 adj',
    (tester) async {
      const participant = ParticipantModel(
        id: 'p1',
        sessionId: 's1',
        role: ParticipantRole.participant,
        displayName: 'Bob',
      );
      final items = [
        const ClaimedItemBreakdown(
          item: BillItemModel(
            id: 'i1',
            sessionId: 's1',
            name: 'Netflix 4K (2026-12)',
            pricePaise: 49900,
            position: 0,
          ),
          sharePaise: 49900,
          sharedCount: 1,
          isHostAssigned: true,
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: ParticipantItemsSheet(
              participant: participant,
              isYou: true,
              items: items,
              itemsSubtotalPaise: 49900,
              summaryTotalPaise: 49900,
              isFinalized: true,
              category: SessionCategory.subscription,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Cycle Subtotal'), findsOneWidget);
      expect(find.text('Tax, Adj. & Rounding'), findsNothing);
      expect(find.text('Final Share'), findsOneWidget);

      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: ParticipantItemsSheet(
              participant: participant,
              isYou: true,
              items: items,
              itemsSubtotalPaise: 49900,
              summaryTotalPaise: 49900,
              isFinalized: true,
              category: SessionCategory.food,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Tax, Adj. & Rounding'), findsOneWidget);
    },
  );

  test('SubscriptionRealtimeWatcher debounces bursts and coalesces in-flight refresh', () async {
    var calls = 0;
    final gate = Completer<void>();
    final watcher =
        SubscriptionRealtimeWatcher(
            client: null,
            channelName: 'test_coalesce',
            debounceDuration: const Duration(milliseconds: 20),
            onRefresh: () async {
              calls++;
              if (calls == 1) {
                await gate.future;
              }
            },
          )
          ..start()
          ..scheduleRefresh()
          ..scheduleRefresh()
          ..scheduleRefresh();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(calls, 1);

    watcher.scheduleRefresh(immediate: true);
    gate.complete();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(calls, 2);

    watcher.dispose();
  });

  testWidgets(
    'SubscriptionsHubScreen clarifies overdue items across different subscriptions',
    (tester) async {
      const hub = SubscriptionsHubModel(
        overdueByHost: [
          OverdueHostBundle(
            hostId: 'h1',
            hostDisplayName: 'Alice',
            totalAmountPaise: 37800,
            cycles: [
              OverdueCycleItem(
                sessionId: 's1',
                templateTitle: 'Netflix 4K',
                iconKey: 'streaming',
                cycleKey: '2026-12',
                amountPaise: 19900,
                payStatus: 'unpaid',
              ),
              OverdueCycleItem(
                sessionId: 's2',
                templateTitle: 'Spotify Family',
                iconKey: 'music',
                cycleKey: '2026-12',
                amountPaise: 17900,
                payStatus: 'unpaid',
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        _wrap(
          const SubscriptionsHubScreen(),
          overrides: [subscriptionsHubProvider.overrideWith((_) async => hub)],
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('2 overdue across 2 subscriptions'), findsOneWidget);
      expect(find.text('Netflix 4K (2026-12)'), findsOneWidget);
      expect(find.text('Spotify Family (2026-12)'), findsOneWidget);
    },
  );

  testWidgets(
    'ParticipantItemsSheet.show displays authoritative weighted share for subscriptions',
    (tester) async {
      const host = ParticipantModel(
        id: 'p-host',
        sessionId: 's-elec',
        role: ParticipantRole.host,
        displayName: 'Alice',
      );
      const guest = ParticipantModel(
        id: 'p-guest',
        sessionId: 's-elec',
        role: ParticipantRole.participant,
        displayName: 'Bob',
      );
      const session = SessionModel(
        id: 's-elec',
        hostId: 'u-host',
        title: 'Electricity (2027-02)',
        category: SessionCategory.subscription,
        currency: 'INR',
        subtotalPaise: 50000,
        taxPaise: 0,
        serviceChargePaise: 0,
        discountPaise: 0,
        roundOffPaise: 0,
        totalPaise: 50000,
        status: SessionStatus.finalized,
        revision: 1,
        items: [
          BillItemModel(
            id: 'i-elec',
            sessionId: 's-elec',
            name: 'Electricity (2027-02)',
            pricePaise: 50000,
            position: 0,
          ),
        ],
      );
      const claims = [
        ClaimModel(
          id: 'c1',
          sessionId: 's-elec',
          itemId: 'i-elec',
          participantId: 'p-host',
          source: ClaimSource.hostAssigned,
        ),
        ClaimModel(
          id: 'c2',
          sessionId: 's-elec',
          itemId: 'i-elec',
          participantId: 'p-guest',
          source: ClaimSource.hostAssigned,
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          Scaffold(
            body: Builder(
              builder: (ctx) => Column(
                children: [
                  ElevatedButton(
                    onPressed: () => ParticipantItemsSheet.show(
                      ctx,
                      participant: guest,
                      isYou: true,
                      session: session,
                      claims: claims,
                      isFinalized: true,
                      summaryTotalPaise: 16667,
                    ),
                    child: const Text('Open Self'),
                  ),
                  ElevatedButton(
                    onPressed: () => ParticipantItemsSheet.show(
                      ctx,
                      participant: host,
                      isYou: false,
                      session: session,
                      claims: claims,
                      isFinalized: true,
                      showSummary: false,
                    ),
                    child: const Text('Open Other'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Self'));
      await tester.pumpAndSettle();
      expect(find.text('Weighted split'), findsOneWidget);
      expect(find.text('₹166.67'), findsNWidgets(3));
      expect(find.text('Tax, Adj. & Rounding'), findsNothing);
      expect(find.text('-₹83.33'), findsNothing);

      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open Other'));
      await tester.pumpAndSettle();
      expect(find.text('Private share'), findsOneWidget);
      expect(find.text('₹250.00'), findsNothing);
    },
  );

  testWidgets(
    'SubscriptionFormScreen shows Delete draft button and confirmation dialog',
    (tester) async {
      await tester.pumpWidget(_wrap(const SubscriptionFormScreen()));
      await tester.pumpAndSettle();

      final deleteBtn = find.byTooltip('Delete draft');
      expect(deleteBtn, findsOneWidget);

      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();

      expect(find.text('Delete draft?'), findsOneWidget);
      expect(find.text('Delete Draft'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);

      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Delete draft?'), findsNothing);
    },
  );

  testWidgets(
    'SubscriptionVariableCycleScreen offers Scan Document, Photo, and PDF import',
    (tester) async {
      var scanCalls = 0;
      var photoCalls = 0;
      var pdfCalls = 0;
      final fakeSubRepo = _FakeParseBillSubscriptionRepo();
      final jpegBytes = Uint8List.fromList([
        0xFF,
        0xD8,
        0xFF,
        0xE0,
        0x00,
        0x10,
      ]);
      final pdfBytes = Uint8List.fromList([0x25, 0x50, 0x44, 0x46, 0x2D, 0x31]);
      final captureService = ReceiptCaptureService(
        scanPagesDelegate: (_) async {
          scanCalls++;
          return const ['/tmp/mock_page.jpg'];
        },
        compressImageDelegate: (_) async => jpegBytes,
        cleanCacheDelegate: () async {},
        pickGalleryDelegate: () async {
          photoCalls++;
          return ReceiptDocumentFile(
            bytes: jpegBytes,
            filename: 'bill.jpg',
            mimeType: 'image/jpeg',
            sizeInBytes: jpegBytes.length,
          );
        },
        pickPdfDelegate: () async {
          pdfCalls++;
          return ReceiptDocumentFile(
            bytes: pdfBytes,
            filename: 'kseb.pdf',
            mimeType: 'application/pdf',
            sizeInBytes: pdfBytes.length,
          );
        },
      );

      await tester.pumpWidget(
        _wrap(
          SubscriptionVariableCycleScreen(
            sessionId: 's-var-1',
            captureService: captureService,
          ),
          overrides: [
            sessionRepositoryProvider.overrideWithValue(
              _FakeVariableSessionRepo(),
            ),
            subscriptionRepositoryProvider.overrideWithValue(fakeSubRepo),
            authNotifierProvider.overrideWith(
              () => _StubAuthNotifier(
                const AppAuthState(
                  user: UserModel(id: 'h1', displayName: 'Alice'),
                ),
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Opens dialog showing all 3 options
      await tester.tap(find.text('Scan or Import Bill'));
      await tester.pumpAndSettle();
      expect(find.text('Scan Document'), findsOneWidget);
      expect(find.text('Select from Photo'), findsOneWidget);
      expect(find.text('Select PDF'), findsOneWidget);

      // Selecting PDF uses pickPdfDelegate and parses extracted total
      await tester.tap(find.text('Select PDF'));
      await tester.pumpAndSettle();
      expect(pdfCalls, 1);
      expect(photoCalls, 0);
      expect(scanCalls, 0);
      expect(fakeSubRepo.lastMimeType, 'application/pdf');
      expect(find.text('1955.00'), findsOneWidget);

      // Re-open and pick Scan Document
      await tester.tap(find.text('Scan or Import Bill'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Scan Document'));
      await tester.pumpAndSettle();
      expect(scanCalls, 1);
      expect(fakeSubRepo.lastMimeType, 'image/jpeg');
    },
  );

  testWidgets(
    'SubscriptionVariableCycleScreen loads saved template weights and previews weighted shares',
    (tester) async {
      final weightedDetail = TemplateDetailModel(
        template: RecurringTemplateModel(
          id: 'tpl-w1',
          hostId: 'h1',
          title: 'Electricity',
          iconKey: 'electricity',
          mode: SubscriptionAmountMode.variable,
          splitRule: SubscriptionSplitRule.weight,
          cadence: SubscriptionCadence.monthly,
          billingDay: 1,
          nextRunDate: DateTime.utc(2027, 3),
          isActive: true,
          isHost: true,
          activeMemberCount: 2,
        ),
        members: const [
          RecurringMemberModel(
            id: 'm1',
            templateId: 'tpl-w1',
            userId: 'h1',
            role: 'host',
            displayName: 'Alice',
            rule: SubscriptionSplitRule.weight,
            shareValue: 40,
            isActive: true,
          ),
          RecurringMemberModel(
            id: 'm2',
            templateId: 'tpl-w1',
            userId: 'u2',
            role: 'participant',
            displayName: 'Bob',
            rule: SubscriptionSplitRule.weight,
            shareValue: 30,
            isActive: true,
          ),
        ],
      );
      final fakeSubRepo = _FakeParseBillSubscriptionRepo(
        templateDetail: weightedDetail,
      );

      await tester.pumpWidget(
        _wrap(
          const SubscriptionVariableCycleScreen(sessionId: 's-var-w1'),
          overrides: [
            sessionRepositoryProvider.overrideWithValue(
              _FakeVariableSessionRepo(templateId: 'tpl-w1'),
            ),
            subscriptionRepositoryProvider.overrideWithValue(fakeSubRepo),
            authNotifierProvider.overrideWith(
              () => _StubAuthNotifier(
                const AppAuthState(
                  user: UserModel(id: 'h1', displayName: 'Alice'),
                ),
              ),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // Saved weights are visible before toggling Override split weights
      await tester.scrollUntilVisible(
        find.text('Weight 40'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Weight 40'), findsOneWidget);
      expect(find.text('Weight 30'), findsOneWidget);

      // Toggling Override split weights pre-populates TextFields with 40 and 30
      await tester.tap(find.text('Override split weights'));
      await tester.pumpAndSettle();
      final weightFields = tester
          .widgetList<TextField>(find.byType(TextField))
          .where((tf) => tf.decoration?.labelText == 'Weight')
          .map((tf) => tf.controller?.text)
          .toList();
      expect(weightFields, ['40', '30']);
    },
  );
}
