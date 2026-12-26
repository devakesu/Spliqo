import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/logging/app_logger.dart';

/// Centralized Riverpod observer forwarding unexpected provider failures to [AppLogger].
final class AppProviderObserver extends ProviderObserver {
  const new();

  @override
  void providerDidFail(
    ProviderObserverContext context,
    Object error,
    StackTrace stackTrace,
  ) {
    AppLogger.recordError(
      error,
      stackTrace,
      context: 'riverpod_provider',
      extras: <String, Object?>{
        'provider':
            context.provider.name ?? context.provider.runtimeType.toString(),
      },
    );
  }
}
