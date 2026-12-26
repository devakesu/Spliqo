// DEFERRED: Events & Group Trips is marked Coming Soon and gated behind eventsFeatureEnabledProvider.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/data/repositories/event_repository.dart';
import 'package:spliqo/domain/models/event_models.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';

final Provider<EventRepository> eventRepositoryProvider =
    Provider<EventRepository>((ref) {
      return EventRepository(apiClient: ref.watch(apiClientProvider));
    });

final FutureProvider<EventsHubModel> eventsHubProvider =
    FutureProvider<EventsHubModel>((ref) async {
      // SECURITY: Key cache to authenticated user id so account switches never
      // surface stale cross-account data.
      ref.watch(authNotifierProvider.select((s) => s.user?.id));
      final repo = ref.watch(eventRepositoryProvider);
      return await repo.fetchHub();
    });

// Riverpod 3 internal family builder type is not publicly exported.
// ignore: specify_nonobvious_property_types
final eventDetailProvider = FutureProvider.family<EventDetailModel, String>((
  ref,
  eventId,
) async {
  // SECURITY: Key cache to authenticated user id so account switches never
  // surface stale cross-account data.
  ref.watch(authNotifierProvider.select((s) => s.user?.id));
  final repo = ref.watch(eventRepositoryProvider);
  return await repo.fetchEventDetail(eventId);
});
