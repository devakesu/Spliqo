import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:spliqo/core/config/app_config.dart';
import 'package:spliqo/core/logging/app_provider_observer.dart';
import 'package:spliqo/core/logging/sentry_bootstrap.dart';
import 'package:spliqo/core/router/app_router.dart';
import 'package:spliqo/core/theme/app_theme.dart';
import 'package:spliqo/presentation/widgets/auth_widgets.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await runWithSentry(() async {
    const config = AppConfig.current;
    if (config.supabaseUrl.isNotEmpty &&
        config.supabasePublishableKey.isNotEmpty) {
      await Supabase.initialize(
        url: config.supabaseUrl,
        publishableKey: config.supabasePublishableKey,
        authOptions: const FlutterAuthClientOptions(detectSessionInUri: false),
      );
    }

    runApp(
      const ProviderScope(
        observers: [AppProviderObserver()],
        child: SpliqoApp(),
      ),
    );
  });
}

class SpliqoApp extends ConsumerWidget {
  const new({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);

    ref.listen<String?>(
      authNotifierProvider.select((s) => s.deepLinkErrorMessage),
      (previous, next) {
        if (next == null || next.isEmpty) {
          return;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          ref.read(authNotifierProvider.notifier).clearDeepLinkError();
          final navContext = rootNavigatorKey.currentContext;
          if (navContext == null || !navContext.mounted) {
            return;
          }
          unawaited(showAuthDeepLinkErrorDialog(navContext, message: next));
        });
      },
    );

    return MaterialApp.router(
      title: AppConfig.current.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      routerConfig: router,
    );
  }
}
