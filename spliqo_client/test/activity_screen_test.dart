import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/data/repositories/activity_repository.dart';
import 'package:spliqo/data/repositories/subscription_repository.dart';
import 'package:spliqo/domain/models/activity_models.dart';
import 'package:spliqo/domain/models/session.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/presentation/screens/activity_screen.dart';
import 'package:spliqo/presentation/widgets/activity_cards.dart';
import 'package:spliqo/state/activity_providers.dart';
import 'package:spliqo/state/activity_realtime.dart';
import 'package:spliqo/state/subscription_providers.dart';

class _FakeActivityRepository extends ActivityRepository {
  new({
    this.overview = const ActivityOverviewModel(),
    this.historyPages = const <ActivityHistoryPageModel>[],
    this.throwOverview = false,
  }) : super(apiClient: ApiClient(baseUrl: 'http://localhost'));

  ActivityOverviewModel overview;
  List<ActivityHistoryPageModel> historyPages;
  bool throwOverview;
  int historyCallCount = 0;
  ActivityFilterStatus? lastStatus;
  ActivityFilterCategory? lastCategory;
  String? lastCursor;

  @override
  Future<ActivityOverviewModel> fetchOverview() async {
    if (throwOverview) {
      throw Exception('offline');
    }
    return overview;
  }

  @override
  Future<ActivityHistoryPageModel> fetchHistory({
    required ActivityFilterStatus status,
    required ActivityFilterCategory category,
    String? cursor,
    int limit = 25,
  }) async {
    lastStatus = status;
    lastCategory = category;
    lastCursor = cursor;
    final idx = historyCallCount++;
    if (idx < historyPages.length) {
      return historyPages[idx];
    }
    return const ActivityHistoryPageModel();
  }
}

class _FakeConfirmSubscriptionRepo extends SubscriptionRepository {
  new() : super(apiClient: ApiClient(baseUrl: 'http://localhost'));

  int confirmCalls = 0;

  @override
  Future<int> confirmCombinedPayments({
    required String action,
    required List<HostPendingCycleRef> items,
    String? idempotencyKey,
  }) async {
    confirmCalls++;
    return items.length;
  }
}

ActivityOverviewModel _richOverview() {
  final now = DateTime.now();
  return ActivityOverviewModel(
    totalHistoryCount: 12,
    balances: const ActivityBalanceSummary(
      youOwePaise: 98633,
      youOweCount: 3,
      payLaterPaise: 25000,
      payLaterCount: 1,
      awaitingConfirmationOutgoingPaise: 15000,
      awaitingConfirmationOutgoingCount: 1,
      owedToYouPaise: 48000,
      owedToYouCount: 2,
      pendingConfirmationsIncomingCount: 2,
      pendingConfirmationsIncomingPaise: 48000,
    ),
    hostPendingSubscriptions: const [
      HostPendingMemberBundle(
        memberUserId: 'u-riya',
        memberDisplayName: 'Riya',
        totalAmountPaise: 30000,
        cycles: [
          HostPendingCycleRef(
            sessionId: 's-sub-host',
            participantId: 'p-riya',
            templateTitle: 'WiFi',
            cycleKey: '2026-12',
            amountPaise: 30000,
          ),
        ],
      ),
    ],
    pendingConfirmationsTransfers: [
      ActivityTransferItem(
        transferId: 'tr-in-1',
        sessionId: 's-mp-1',
        sessionTitle: 'Blinkit Haul',
        sessionCategory: SessionCategory.otherPurchase,
        fromName: 'Kabir',
        toName: 'You',
        direction: ActivityTransferDirection.incoming,
        amountPaise: 18000,
        payStatus: PayStatus.pending,
        updatedAt: now,
      ),
    ],
    pendingVariableBills: const [
      SubscriptionCycleSummary(
        sessionId: 's-var-1',
        templateId: 'tpl-elec',
        cycleKey: '2026-12',
        title: 'Electricity Bill',
        status: 'draft',
        totalPaise: 0,
        hostId: 'u-me',
        hostDisplayName: 'You',
      ),
    ],
    overdueSubscriptions: const [
      OverdueHostBundle(
        hostId: 'u-host',
        hostDisplayName: 'Meera',
        totalAmountPaise: 21633,
        cycles: [
          OverdueCycleItem(
            sessionId: 's-sub-1',
            templateId: 'tpl-nf',
            templateTitle: 'Netflix 4K',
            iconKey: 'streaming',
            cycleKey: '2026-12',
            amountPaise: 21633,
            payStatus: 'unpaid',
          ),
        ],
      ),
    ],
    overdueSubscriptionNudges: const {'s-sub-1': ActivityNudgeKind.day3},
    payLaterSessions: [
      ActivitySessionItem(
        sessionId: 's-pl-1',
        title: 'Cafe Lunch',
        category: SessionCategory.food,
        status: SessionStatus.finalized,
        totalPaise: 100000,
        myRole: ParticipantRole.participant,
        isHost: false,
        hostDisplayName: 'Riya',
        myFinalAmountPaise: 25000,
        myPayPreference: PayPreference.payLater,
        updatedAt: now,
      ),
    ],
    unpaidSessions: [
      ActivitySessionItem(
        sessionId: 's-unpaid-1',
        title: 'Paragon Dinner',
        category: SessionCategory.food,
        status: SessionStatus.finalized,
        totalPaise: 150000,
        myRole: ParticipantRole.participant,
        isHost: false,
        hostDisplayName: 'Kabir',
        myFinalAmountPaise: 52000,
        myPayPreference: PayPreference.payToHost,
        updatedAt: now,
      ),
    ],
    liveSessions: [
      ActivitySessionItem(
        sessionId: 's-live-1',
        title: 'Airport Cab',
        category: SessionCategory.travelRide,
        status: SessionStatus.active,
        totalPaise: 65000,
        myRole: ParticipantRole.host,
        isHost: true,
        participantCount: 3,
        completedCount: 1,
        updatedAt: now,
      ),
    ],
    upcomingSubscriptions: [
      ActivityUpcomingSubscriptionItem(
        templateId: 'tpl-wifi',
        title: 'ACT Broadband',
        iconKey: 'wifi',
        mode: SubscriptionAmountMode.fixed,
        cadence: SubscriptionCadence.monthly,
        defaultAmountPaise: 119900,
        nextRunDate: now.add(const Duration(days: 3)),
        activeMemberCount: 3,
      ),
    ],
  );
}

void main() {
  test('ActivityOverviewModel parses JSON and computes getters accurately', () {
    final model = ActivityOverviewModel.fromJson(const {
      'balances': {
        'you_owe_paise': 40000,
        'you_owe_count': 1,
        'owed_to_you_paise': 0,
        'owed_to_you_count': 0,
      },
      'unpaid_sessions': [
        {
          'session_id': 's1',
          'title': 'Dosa Plaza',
          'category': 'food',
          'status': 'finalized',
          'total_paise': 80000,
          'my_role': 'participant',
          'is_host': false,
          'my_final_amount_paise': 40000,
          'my_pay_preference': 'pay_to_host',
          'my_pay_status': 'unpaid',
          'latest_nudge_kind': 'day_7',
        },
      ],
      'total_history_count': 1,
    });

    expect(model.balances.youOwePaise, 40000);
    expect(model.unpaidSessions.first.latestNudgeKind, ActivityNudgeKind.day7);
    expect(model.actionCount, 1);
    expect(model.hasActionableItems, isTrue);
    expect(model.isBrandNewEmpty, isFalse);
  });

  testWidgets(
    'ActivityScreen renders Final Balance Strip, all priority sections, and inline confirm',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final fakeRepo = _FakeActivityRepository(overview: _richOverview());
      final fakeSubRepo = _FakeConfirmSubscriptionRepo();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activityRepositoryProvider.overrideWithValue(fakeRepo),
            subscriptionRepositoryProvider.overrideWithValue(fakeSubRepo),
            activityRealtimeEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const ActivityScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(AppStrings.activityFinalOnlyCaption), findsOneWidget);
      expect(find.text('₹986.33'), findsOneWidget);
      expect(find.text('₹480.00'), findsOneWidget);
      expect(
        find.text(AppStrings.activitySectionConfirmPayments),
        findsWidgets,
      );
      expect(
        find.text(AppStrings.activitySectionInvitesAndBills),
        findsOneWidget,
      );
      expect(find.text(AppStrings.activitySectionYouOwe), findsWidgets);
      expect(
        find.text(AppStrings.activitySectionInProgressUpcoming),
        findsOneWidget,
      );
      expect(find.text('3d overdue'), findsOneWidget);
      expect(find.text('Electricity Bill'), findsOneWidget);
      expect(find.text('Blinkit Haul'), findsOneWidget);
      expect(find.text('Cafe Lunch'), findsOneWidget);
      expect(find.text('Paragon Dinner'), findsOneWidget);
      expect(find.text('Airport Cab'), findsOneWidget);
      expect(find.text('ACT Broadband'), findsOneWidget);

      // Verify >= 48dp touch target on segment toggle
      final segSize = tester.getSize(
        find.byKey(const ValueKey('activity_segment_action')),
      );
      expect(segSize.height, greaterThanOrEqualTo(48));

      // Tap inline subscription confirm button
      await tester.tap(find.text('Confirm Payment'));
      await tester.pumpAndSettle();
      expect(fakeSubRepo.confirmCalls, 1);
      expect(
        find.textContaining('Confirmed 1 payment from Riya'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'ActivityScreen switches to All Splits, filters, groups dates, and paginates',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final now = DateTime.now();
      final older = now.subtract(const Duration(days: 60));
      final fakeRepo = _FakeActivityRepository(
        overview: _richOverview(),
        historyPages: [
          ActivityHistoryPageModel(
            items: [
              ActivitySessionItem(
                sessionId: 'h1',
                title: 'Today Brunch',
                category: SessionCategory.food,
                status: SessionStatus.finalized,
                totalPaise: 90000,
                myRole: ParticipantRole.host,
                isHost: true,
                isSettled: true,
                updatedAt: now,
              ),
            ],
            nextCursor: 'cursor-1',
            hasMore: true,
          ),
          ActivityHistoryPageModel(
            items: [
              ActivitySessionItem(
                sessionId: 'h2',
                title: 'Older Concert',
                category: SessionCategory.otherTicket,
                status: SessionStatus.finalized,
                totalPaise: 240000,
                myRole: ParticipantRole.participant,
                isHost: false,
                isSettled: true,
                myFinalAmountPaise: 120000,
                myPayStatus: PayStatus.paid,
                updatedAt: older,
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activityRepositoryProvider.overrideWithValue(fakeRepo),
            activityRealtimeEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const ActivityScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('activity_segment_all')));
      await tester.pumpAndSettle();

      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Today Brunch'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('activity_load_more_btn')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('activity_load_more_btn')));
      await tester.pumpAndSettle();

      expect(fakeRepo.lastCursor, 'cursor-1');
      expect(find.text('Earlier'), findsOneWidget);
      expect(find.text('Older Concert'), findsOneWidget);

      await tester.tap(
        find.byKey(const ValueKey('activity_filter_status_trigger')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('activity_filter_status_settled')),
      );
      await tester.pumpAndSettle();
      expect(fakeRepo.lastStatus, ActivityFilterStatus.settled);
      expect(
        find.byKey(const ValueKey('activity_filter_clear_btn')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const ValueKey('activity_filter_clear_btn')));
      await tester.pumpAndSettle();
      expect(fakeRepo.lastStatus, ActivityFilterStatus.all);
      expect(fakeRepo.lastCategory, ActivityFilterCategory.all);
    },
  );

  testWidgets(
    'ActivityScreen renders All caught up, empty, and error states cleanly in dark mode at 1.3x scale',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // 1. All caught up (has history, zero pending items)
      final caughtUpRepo = _FakeActivityRepository(
        overview: const ActivityOverviewModel(totalHistoryCount: 5),
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activityRepositoryProvider.overrideWithValue(caughtUpRepo),
            activityRealtimeEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
                disableAnimations: true,
              ),
              child: child!,
            ),
            home: const ActivityScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.activityAllCaughtUpTitle), findsOneWidget);
      expect(tester.takeException(), isNull);

      // 2. Brand new empty state
      final emptyRepo = _FakeActivityRepository();
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            activityRepositoryProvider.overrideWithValue(emptyRepo),
            activityRealtimeEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const ActivityScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.activityEmptyTitle), findsOneWidget);
      expect(find.byType(ActivityBalanceStrip), findsNothing);

      // 3. Error + retry
      final errorRepo = _FakeActivityRepository(throwOverview: true);
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            activityRepositoryProvider.overrideWithValue(errorRepo),
            activityRealtimeEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const ActivityScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(AppStrings.activityLoadError), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    },
  );

  testWidgets(
    'Non-host multi-payer payee sees To collect instead of Owed to Host in All Splits',
    (tester) async {
      final now = DateTime.now();
      final fakeRepo = _FakeActivityRepository(
        overview: const ActivityOverviewModel(totalHistoryCount: 1),
        historyPages: [
          ActivityHistoryPageModel(
            items: [
              ActivitySessionItem(
                sessionId: 'mp-payee-1',
                title: 'Weekend Groceries',
                category: SessionCategory.otherPurchase,
                status: SessionStatus.finalized,
                totalPaise: 200000,
                myRole: ParticipantRole.participant,
                isHost: false,
                hostDisplayName: 'Riya',
                hasTransfers: true,
                unpaidCount: 1,
                outstandingPaise: 75000,
                updatedAt: now,
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            activityRepositoryProvider.overrideWithValue(fakeRepo),
            activityRealtimeEnabledProvider.overrideWithValue(false),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: const ActivityScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('activity_segment_all')));
      await tester.pumpAndSettle();

      expect(find.text('Weekend Groceries'), findsOneWidget);
      expect(find.text('To collect'), findsOneWidget);
      expect(find.text('₹750.00'), findsOneWidget);
      expect(find.textContaining('Owed to'), findsNothing);
    },
  );
}
