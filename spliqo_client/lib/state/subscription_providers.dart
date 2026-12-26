import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:spliqo/data/repositories/subscription_repository.dart';
import 'package:spliqo/domain/models/subscription_models.dart';
import 'package:spliqo/state/auth_provider.dart';
import 'package:spliqo/state/session_providers.dart';

final Provider<SubscriptionRepository> subscriptionRepositoryProvider =
    Provider<SubscriptionRepository>((ref) {
      return SubscriptionRepository(apiClient: ref.watch(apiClientProvider));
    });

final FutureProvider<SubscriptionsHubModel> subscriptionsHubProvider =
    FutureProvider<SubscriptionsHubModel>((ref) async {
      // SECURITY: Key cache to authenticated user id so account switches never
      // surface stale cross-account data.
      ref.watch(authNotifierProvider.select((s) => s.user?.id));
      return await ref.watch(subscriptionRepositoryProvider).fetchHub();
    });

// Riverpod 3 internal family builder type is not publicly exported.
// Kept non-autoDispose for stale-while-revalidate when navigating back & forth;
// keyed on auth user id for account isolation.
// ignore: specify_nonobvious_property_types
final _subscriptionTemplateDetailFamily =
    FutureProvider.family<TemplateDetailModel, String>((ref, templateId) async {
      ref.watch(authNotifierProvider.select((s) => s.user?.id));
      return await ref
          .watch(subscriptionRepositoryProvider)
          .fetchTemplateDetail(templateId);
    });

FutureProvider<TemplateDetailModel> subscriptionTemplateDetailProvider(
  String templateId,
) => _subscriptionTemplateDetailFamily(templateId);
