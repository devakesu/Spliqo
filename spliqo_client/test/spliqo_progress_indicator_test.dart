import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/presentation/widgets/spliqo_progress_indicator.dart';

void main() {
  group('SpliqoProgressIndicator Widget Tests', () {
    testWidgets('renders default, compact, and large variants in light mode', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: Column(
              children: [
                SpliqoProgressIndicator(),
                SpliqoProgressIndicator.compact(),
                SpliqoProgressIndicator.large(),
              ],
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 250));
      expect(find.byType(SpliqoProgressIndicator), findsNWidgets(3));
      expect(find.bySemanticsLabel('Loading'), findsNWidgets(3));
    });

    testWidgets('respects disableAnimations and settles cleanly in dark mode', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: const MediaQuery(
            data: MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: SpliqoLoadingState(
                label: 'Syncing split room',
                subtitle: 'Fetching latest claims',
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.byType(SpliqoLoadingState), findsOneWidget);
      expect(find.byType(SpliqoProgressIndicator), findsOneWidget);
      expect(find.text('Syncing split room'), findsOneWidget);
      expect(find.text('Fetching latest claims'), findsOneWidget);
    });
  });

  group('SpliqoLinearProgress Widget Tests', () {
    testWidgets('renders determinate bar with animated progress semantics', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: const Scaffold(
            body: SpliqoLinearProgress(value: 0.6, height: 7),
          ),
        ),
      );

      await tester.pumpAndSettle();
      expect(find.byType(SpliqoLinearProgress), findsOneWidget);
      expect(find.bySemanticsLabel('Progress 60%'), findsOneWidget);
    });

    testWidgets(
      'renders indeterminate bar statically when animations disabled',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.darkTheme,
            home: const MediaQuery(
              data: MediaQueryData(disableAnimations: true),
              child: Scaffold(body: SpliqoLinearProgress(height: 3)),
            ),
          ),
        );

        await tester.pumpAndSettle();
        expect(find.byType(SpliqoLinearProgress), findsOneWidget);
        expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      },
    );
  });
}
