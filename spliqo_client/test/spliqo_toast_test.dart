import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/presentation/widgets/spliqo_toast.dart';

void main() {
  Widget wrapApp({
    required Widget child,
    bool dark = false,
    bool disableAnimations = false,
  }) {
    return MaterialApp(
      theme: dark ? AppTheme.darkTheme : AppTheme.lightTheme,
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: disableAnimations),
        child: Scaffold(body: child),
      ),
    );
  }

  group('SpliqoToast Widget Tests', () {
    testWidgets('renders all 4 semantic variants without using SnackBar', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapApp(
          child: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => SpliqoToast.success(context, 'Saved!'),
                  child: const Text('Success'),
                ),
                TextButton(
                  onPressed: () => SpliqoToast.error(context, 'Failed!'),
                  child: const Text('Error'),
                ),
                TextButton(
                  onPressed: () => SpliqoToast.warning(context, 'Careful!'),
                  child: const Text('Warning'),
                ),
                TextButton(
                  onPressed: () => SpliqoToast.info(context, 'Heads up!'),
                  child: const Text('Info'),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('Success'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('Saved!'), findsOneWidget);
      expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      // Replacing toast removes previous one immediately (no stacking).
      await tester.tap(find.text('Error'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('Saved!'), findsNothing);
      expect(find.text('Failed!'), findsOneWidget);
      expect(find.byIcon(Icons.error_rounded), findsOneWidget);

      await tester.tap(find.text('Warning'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('Careful!'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);

      await tester.tap(find.text('Info'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(find.text('Heads up!'), findsOneWidget);
      expect(find.byIcon(Icons.info_rounded), findsOneWidget);

      // Auto-dismiss cleans up completely.
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.text('Heads up!'), findsNothing);
    });

    testWidgets('supports action button callback and manual dismiss', (
      tester,
    ) async {
      var undoTapped = false;

      await tester.pumpWidget(
        wrapApp(
          dark: true,
          disableAnimations: true,
          child: Builder(
            builder: (context) => Column(
              children: [
                TextButton(
                  onPressed: () => SpliqoToast.info(
                    context,
                    'Item removed.',
                    actionLabel: 'Undo',
                    onAction: () => undoTapped = true,
                  ),
                  child: const Text('Show Undo'),
                ),
                TextButton(
                  onPressed: () => SpliqoToast.success(context, 'Copied link'),
                  child: const Text('Show Copy'),
                ),
              ],
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Undo'));
      await tester.pump();
      expect(find.text('Item removed.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pump();
      expect(undoTapped, isTrue);
      expect(find.text('Item removed.'), findsNothing);

      await tester.tap(find.text('Show Copy'));
      await tester.pump();
      expect(find.text('Copied link'), findsOneWidget);
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump();
      expect(find.text('Copied link'), findsNothing);
    });

    testWidgets('tears down cleanly with active timer still running', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapApp(
          child: Builder(
            builder: (context) => TextButton(
              onPressed: () => SpliqoToast.info(context, 'Temporary toast'),
              child: const Text('Trigger'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Trigger'));
      await tester.pump();
      expect(find.text('Temporary toast'), findsOneWidget);

      // Replace tree immediately — state dispose must cancel timer without error.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  });
}
