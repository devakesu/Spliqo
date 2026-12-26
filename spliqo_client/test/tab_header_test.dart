import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/constants/app_strings.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/domain/models/activity_models.dart';
import 'package:spliqo/presentation/screens/activity_screen.dart';
import 'package:spliqo/presentation/screens/home_screen.dart';
import 'package:spliqo/presentation/widgets/spliqo_tab_header.dart';
import 'package:spliqo/state/activity_providers.dart';
import 'package:spliqo/state/activity_realtime.dart';
import 'package:spliqo/state/session_providers.dart';

void main() {
  group('Home Intro & SpliqoTabHeader Widget Tests', () {
    testWidgets(
      'HomeScreen omits SpliqoTabHeader and renders enlarged brand logo and intro',
      (tester) async {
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

        expect(find.byType(SpliqoTabHeader), findsNothing);
        final logoFinder = find.byType(Image);
        expect(logoFinder, findsOneWidget);
        expect(tester.getSize(logoFinder).width, greaterThanOrEqualTo(68));
        expect(tester.getSize(logoFinder).height, greaterThanOrEqualTo(68));
        expect(find.text(AppStrings.appName), findsOneWidget);
        expect(find.text(AppStrings.appTagline), findsOneWidget);
        expect(find.text(AppStrings.startNewSplitCTA), findsOneWidget);
        expect(find.text(AppStrings.joinWithCodeCTA), findsOneWidget);
      },
    );

    testWidgets(
      'ActivityScreen renders SpliqoTabHeader with logo in dark mode at 1.3x scale',
      (tester) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              activityOverviewProvider.overrideWith(
                (ref) async => const ActivityOverviewModel(),
              ),
              activityRealtimeEnabledProvider.overrideWithValue(false),
            ],
            child: MaterialApp(
              theme: AppTheme.darkTheme,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: const TextScaler.linear(1.3)),
                child: child!,
              ),
              home: const ActivityScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byType(SpliqoTabHeader), findsOneWidget);
        expect(
          find.descendant(
            of: find.byType(SpliqoTabHeader),
            matching: find.byType(Image),
          ),
          findsOneWidget,
        );
        expect(find.text(AppStrings.activityTitle), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
