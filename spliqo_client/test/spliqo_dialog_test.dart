import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_semantic_colors.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/presentation/widgets/spliqo_dialog.dart';

void main() {
  group('SpliqoDialog Widget Tests', () {
    testWidgets(
      'renders title, icon medallion, content, and actions in light',
      (tester) async {
        var confirmed = false;

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showSpliqoDialog<void>(
                    context: context,
                    builder: (ctx) => SpliqoDialog(
                      title: 'Lock Room?',
                      icon: Icons.lock_outline_rounded,
                      content: const Text('Participants will be locked.'),
                      actions: [
                        OutlinedButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Cancel'),
                        ),
                        ElevatedButton(
                          onPressed: () {
                            confirmed = true;
                            Navigator.of(ctx).pop();
                          },
                          child: const Text('Lock'),
                        ),
                      ],
                    ),
                  ),
                  child: const Text('Open Dialog'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Dialog'));
        await tester.pumpAndSettle();

        expect(find.text('Lock Room?'), findsOneWidget);
        expect(find.text('Participants will be locked.'), findsOneWidget);
        expect(find.byIcon(Icons.lock_outline_rounded), findsOneWidget);

        await tester.tap(find.text('Lock'));
        await tester.pumpAndSettle();
        expect(confirmed, isTrue);
        expect(find.text('Lock Room?'), findsNothing);
      },
    );

    testWidgets('respects disableAnimations in dark mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: MediaQuery(
            data: const MediaQueryData(disableAnimations: true),
            child: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showSpliqoDialog<void>(
                    context: context,
                    builder: (ctx) => SpliqoDialog(
                      title: 'Adjust Tax',
                      icon: Icons.tune_rounded,
                      content: const Text('Enter tax amount.'),
                      actions: [
                        ElevatedButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Done'),
                        ),
                      ],
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('Adjust Tax'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Adjust Tax'), findsNothing);
    });

    test('dark theme uses solid opaque button and tonal fill tokens', () {
      final dark = AppSemanticColors.dark;
      for (final color in [
        dark.actionPrimaryBg,
        dark.actionInfoBg,
        dark.actionSecondaryBg,
        dark.actionWarningBg,
        dark.actionTealBg,
        dark.actionErrorBg,
        dark.actionDisabledBg,
        dark.actionDisabledFg,
        dark.primarySoftBg,
        dark.secondarySoftBg,
        dark.infoSoftBg,
        dark.successSoftBg,
        dark.successBadgeBg,
        dark.warningSoftBg,
        dark.warningBadgeBg,
        dark.tealSoftBg,
        dark.errorSoftBg,
      ]) {
        expect(color.a, 1.0);
      }

      final darkTheme = AppTheme.darkTheme;
      expect(darkTheme.filledButtonTheme.style, isNotNull);
      final elevatedDisabledBg = darkTheme
          .elevatedButtonTheme
          .style
          ?.backgroundColor
          ?.resolve({WidgetState.disabled});
      final filledDisabledBg = darkTheme
          .filledButtonTheme
          .style
          ?.backgroundColor
          ?.resolve({WidgetState.disabled});
      expect(elevatedDisabledBg?.a, 1.0);
      expect(filledDisabledBg?.a, 1.0);
    });
  });
}
