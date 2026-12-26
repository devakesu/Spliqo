import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Centralized compile-time feature flags for deferred features.
abstract final class FeatureFlags {
  /// DEFERRED: Events & Group Trips is marked Coming Soon and gated off
  /// across UI, routing, deep links, and backend APIs.
  static const bool eventsEnabled = false;
}

/// Riverpod provider exposing [FeatureFlags.eventsEnabled] (overridable in tests).
final Provider<bool> eventsFeatureEnabledProvider = Provider<bool>(
  (ref) => FeatureFlags.eventsEnabled,
);
