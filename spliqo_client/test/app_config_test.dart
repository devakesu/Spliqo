import 'package:flutter_test/flutter_test.dart';
import 'package:spliqo/core/config/app_config.dart';

void main() {
  group('AppConfig.resolveBackendUrl Tests', () {
    test('rewrites localhost to 10.0.2.2 on Android in debug mode', () {
      expect(
        AppConfig.resolveBackendUrl(
          configuredUrl: 'http://localhost:8000',
          isAndroid: true,
        ),
        equals('http://10.0.2.2:8000'),
      );
      expect(
        AppConfig.resolveBackendUrl(
          configuredUrl: 'http://127.0.0.1:8000',
          isAndroid: true,
        ),
        equals('http://10.0.2.2:8000'),
      );
    });

    test('keeps localhost on iOS and Linux in debug mode', () {
      expect(
        AppConfig.resolveBackendUrl(
          configuredUrl: 'http://localhost:8000',
        ),
        equals('http://localhost:8000'),
      );
      expect(
        AppConfig.resolveBackendUrl(
          configuredUrl: 'http://localhost:8000',
          isLinux: true,
        ),
        equals('http://localhost:8000'),
      );
    });

    test('preserves explicit production URL in release mode', () {
      expect(
        AppConfig.resolveBackendUrl(
          configuredUrl: 'https://api.spliqo.app',
          isDebug: false,
          isAndroid: true,
        ),
        equals('https://api.spliqo.app'),
      );
    });
  });
}
