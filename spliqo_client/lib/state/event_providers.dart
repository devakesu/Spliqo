// DEFERRED: Events & Group Trips is marked Coming Soon and gated behind eventsFeatureEnabledProvider.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/data/repositories/event_repository.dart';
import 'package:spliqo/domain/models/event_models.dart';
import 'package:spliqo/state/session_providers.dart';

final Provider<EventRepository> eventRepositoryProvider =
    Provider<EventRepository>((ref) {
      return EventRepository(apiClient: ref.watch(apiClientProvider));
    });

final FutureProvider<EventsHubModel> eventsHubProvider =
    FutureProvider<EventsHubModel>((ref) async {
      final repo = ref.watch(eventRepositoryProvider);
      return await repo.fetchHub();
    });

final eventDetailProvider = FutureProvider.family<EventDetailModel, String>((
  ref,
  eventId,
) async {
  final repo = ref.watch(eventRepositoryProvider);
  return await repo.fetchEventDetail(eventId);
});
