import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kDebugMode;

/// Application configuration loaded from compile-time environment variables
/// injected via `--dart-define` (e.g. through Infisical).
///
/// Supports dynamic local backend host resolution during debug mode across
/// Android emulators (`10.0.2.2`) and iOS/desktop (`localhost`).
class AppConfig {
  const new({
    required this.appName,
    required this.appVersion,
    required this.appDomain,
    required String backendUrl,
    required this.supabaseUrl,
    required this.supabasePublishableKey,
    required this.googleWebClientId,
    required this.googleIosClientId,
    required this.sentryDsn,
    required this.environment,
  }) : _configuredBackendUrl = backendUrl;

  final String appName;
  final String appVersion;
  final String appDomain;
  final String _configuredBackendUrl;
  final String supabaseUrl;
  final String supabasePublishableKey;
  final String googleWebClientId;
  final String googleIosClientId;
  final String sentryDsn;
  final String environment;

  bool get isDevelopment =>
      environment == 'development' || environment == 'dev';
  bool get isProduction => environment == 'production' || environment == 'prod';

  /// Resolves an endpoint host for local development.
  static String resolveLocalHost({
    bool isAndroid = false,
    bool isLinux = false,
    bool isTargetingHostDocker = false,
  }) {
    if (isAndroid) {
      return '10.0.2.2';
    }
    if (isLinux && isTargetingHostDocker) {
      return 'host.docker.internal';
    }
    return 'localhost';
  }

  /// Resolves the backend base URL given platform and debug mode context.
  ///
  /// In debug mode (`isDebug`), if `configuredUrl` is empty or targets
  /// `localhost` / `127.0.0.1`, Android dynamically resolves to `10.0.2.2`.
  static String resolveBackendUrl({
    required String configuredUrl,
    bool isDebug = kDebugMode,
    bool isAndroid = false,
    bool isLinux = false,
    bool isTargetingHostDocker = false,
  }) {
    if (!isDebug) {
      return configuredUrl;
    }

    final localHost = resolveLocalHost(
      isAndroid: isAndroid,
      isLinux: isLinux,
      isTargetingHostDocker: isTargetingHostDocker,
    );

    if (configuredUrl.isEmpty) {
      return 'http://$localHost:8000';
    }

    final parsed = Uri.tryParse(configuredUrl);
    if (parsed != null &&
        (parsed.host == 'localhost' || parsed.host == '127.0.0.1')) {
      return parsed.replace(host: localHost).toString();
    }

    return configuredUrl;
  }

  /// Resolved backend base URL for the current platform and build mode.
  String get backendUrl => resolveBackendUrl(
        configuredUrl: _configuredBackendUrl,
        isAndroid: Platform.isAndroid,
        isLinux: Platform.isLinux,
      );

  // ---------------------------------------------------------------------------
  // Compile-time environment defines (--dart-define=KEY=VALUE)
  // ---------------------------------------------------------------------------
  static const String _appName = String.fromEnvironment(
    'APP_NAME',
    defaultValue: 'Spliqo',
  );

  static const String _appVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '0.1.0',
  );

  static const String _appDomain = String.fromEnvironment(
    'APP_DOMAIN',
    defaultValue: 'localhost:8000',
  );

  static const String _backendUrl = String.fromEnvironment(
    'BACKEND_URL',
    defaultValue: 'http://localhost:8000',
  );

  static const String _supabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
  );

  static const String _supabasePublishableKey = String.fromEnvironment(
    'SUPABASE_PUBLISHABLE_KEY',
  );

  static const String _googleWebClientId = String.fromEnvironment(
    'GOOGLE_WEB_CLIENT_ID',
  );

  static const String _googleIosClientId = String.fromEnvironment(
    'GOOGLE_IOS_CLIENT_ID',
  );

  static const String _sentryDsn = String.fromEnvironment(
    'SENTRY_DSN',
  );

  static const String _environment = String.fromEnvironment(
    'ENVIRONMENT',
    defaultValue: 'development',
  );

  /// Current active configuration instance resolved from environment.
  static const AppConfig current = AppConfig(
    appName: _appName,
    appVersion: _appVersion,
    appDomain: _appDomain,
    backendUrl: _backendUrl,
    supabaseUrl: _supabaseUrl,
    supabasePublishableKey: _supabasePublishableKey,
    googleWebClientId: _googleWebClientId,
    googleIosClientId: _googleIosClientId,
    sentryDsn: _sentryDsn,
    environment: _environment,
  );
}
