import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/core/logging/pii_scrubber.dart';
import 'package:spliqo/core/storage/secure_storage_service.dart';
import 'package:spliqo/data/repositories/session_repository.dart';
import 'package:spliqo/domain/models/session.dart';

/// Deterministic short payment reference code matching `app/services/payments_service.py`.
String buildPaymentReference(String sessionId) {
  final cleaned = sessionId.replaceAll('-', '').toUpperCase();
  final slice = cleaned.length > 6 ? cleaned.substring(0, 6) : cleaned;
  return 'SPL-$slice';
}

/// Builds the privacy-safe header label for the pinned payment-assist notification.
///
/// SECURITY: [payeeName] must be a display name only — never a raw UPI ID or phone.
String buildPaymentNotificationHeader({
  required bool isPayToHost,
  required String payeeName,
  required String referenceCode,
  bool isTravel = false,
}) {
  if (!isPayToHost) {
    return isTravel
        ? 'PAY PROVIDER • REF $referenceCode'
        : 'PAY RESTAURANT • REF $referenceCode';
  }
  final cleanPayee = payeeName.trim().isEmpty ? 'host' : payeeName.trim();
  return 'PAY TO $cleanPayee • REF $referenceCode';
}

/// Representation of an installed UPI app returned by the native platform channel.
@immutable
class InstalledUpiApp {
  const new({required this.id, required this.name, this.iconBytes});

  final String id;
  final String name;
  final Uint8List? iconBytes;
}

/// Platform bridge for querying/launching installed UPI apps (home screen only)
/// and posting/cancelling pinned on-device payment-assist notifications.
///
/// SECURITY (STANDARDS.md §11.2 & §11.7):
/// - Never fires P2P `upi://pay` deep links (NPCI blocked).
/// - Never passes raw UPI IDs or phone numbers into notification text.
class PaymentAssistService {
  new({required this._secureStorage, MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.devakesu.apps.spliqo/payment_assist';

  final SecureStorageService _secureStorage;
  final MethodChannel _channel;

  Future<List<InstalledUpiApp>> getInstalledUpiApps() async {
    try {
      final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
        'getInstalledUpiApps',
      );
      if (raw == null || raw.isEmpty) {
        return const <InstalledUpiApp>[];
      }
      final apps = <InstalledUpiApp>[];
      for (final entry in raw) {
        final id = entry['id'];
        final name = entry['name'];
        if (id is! String || id.isEmpty || name is! String || name.isEmpty) {
          continue;
        }
        final rawIcon = entry['iconBytes'];
        Uint8List? iconBytes;
        if (rawIcon is Uint8List && rawIcon.isNotEmpty) {
          iconBytes = rawIcon;
        }
        apps.add(InstalledUpiApp(id: id, name: name, iconBytes: iconBytes));
      }
      return apps;
    } on MissingPluginException {
      return const <InstalledUpiApp>[];
    } on PlatformException {
      return const <InstalledUpiApp>[];
    }
  }

  /// Launches the selected UPI app's home screen only (never a `upi://pay` URI).
  Future<bool> launchUpiApp(String appId) async {
    try {
      final launched = await _channel.invokeMethod<bool>('launchUpiApp', {
        'id': appId,
      });
      return launched ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Posts a high-visibility pinned local notification displaying the large exact
  /// amount and short reference code (`VISIBILITY_PRIVATE`, redacted lock screen).
  ///
  /// SECURITY: Callers MUST NOT pass raw UPI IDs or phone numbers in any field.
  Future<bool> showPaymentNotification({
    required String sessionId,
    required String headerLabel,
    required String formattedAmount,
    required String subtitle,
  }) async {
    try {
      // SECURITY (STANDARDS.md §11.7): Defensively scrub display text so
      // emails, phone numbers, or UPI IDs can never leak into OS notifications.
      final safeHeader = PiiScrubber.scrubText(headerLabel);
      final safeSubtitle = PiiScrubber.scrubText(subtitle);
      final posted = await _channel.invokeMethod<bool>(
        'showPaymentNotification',
        {
          'sessionId': sessionId,
          'headerLabel': safeHeader,
          'formattedAmount': formattedAmount,
          'subtitle': safeSubtitle,
        },
      );
      if (posted == true) {
        final active = await _secureStorage
            .getActivePaymentNotificationSessionIds();
        await _secureStorage.saveActivePaymentNotificationSessionIds({
          ...active,
          sessionId,
        });
      }
      return posted ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Cancels the pinned notification for [sessionId] and removes it from tracking.
  Future<void> cancelForSession(String sessionId) async {
    try {
      await _channel.invokeMethod<void>('cancelPaymentNotification', {
        'sessionId': sessionId,
      });
    } on MissingPluginException {
      // Ignore in widget tests / unsupported desktop platforms.
    } on PlatformException {
      // Best-effort native cancellation; still update tracked set below.
    }
    try {
      final active = await _secureStorage
          .getActivePaymentNotificationSessionIds();
      if (active.contains(sessionId)) {
        final next = <String>{...active}..remove(sessionId);
        await _secureStorage.saveActivePaymentNotificationSessionIds(next);
      }
    } on Object {
      // Ignore storage read/write error on best-effort cleanup.
    }
  }

  /// Reconciles tracked notifications on startup/resume so notifications for
  /// sessions confirmed as `paid` (or cancelled/deleted) while the app was
  /// backgrounded or killed are immediately cleared.
  Future<void> reconcileActiveNotifications(SessionRepository repo) async {
    final active = await _secureStorage
        .getActivePaymentNotificationSessionIds();
    if (active.isEmpty) {
      return;
    }
    for (final sessionId in active) {
      try {
        final session = await repo.fetchSession(sessionId);
        if (session.status == SessionStatus.cancelled) {
          await cancelForSession(sessionId);
          continue;
        }
        final settlements = await repo.fetchSettlements(sessionId);
        if (settlements.isEmpty) {
          continue;
        }
        final allPaid = settlements.every((s) => s.payStatus == PayStatus.paid);
        if (allPaid) {
          await cancelForSession(sessionId);
        }
      } on Object {
        // Offline or transient failure: keep ID tracked so next resume retries.
      }
    }
  }
}

final Provider<PaymentAssistService> paymentAssistServiceProvider =
    Provider<PaymentAssistService>((ref) {
      return PaymentAssistService(
        secureStorage: ref.watch(secureStorageServiceProvider),
      );
    });
