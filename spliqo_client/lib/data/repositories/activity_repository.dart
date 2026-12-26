import 'package:spliqo/data/datasources/api_client.dart';
import 'package:spliqo/domain/models/activity_models.dart';

/// Repository for the unified Activity tab overview and keyset-paginated ledger.
class ActivityRepository {
  new({required this._apiClient});

  final ApiClient _apiClient;

  Future<ActivityOverviewModel> fetchOverview() async {
    final json = await _apiClient.get('/activity/overview');
    return ActivityOverviewModel.fromJson(json);
  }

  Future<ActivityHistoryPageModel> fetchHistory({
    required ActivityFilterStatus status,
    required ActivityFilterCategory category,
    String? cursor,
    int limit = 25,
  }) async {
    final qp = <String, String>{
      'status': status.apiValue,
      'category': category.apiValue,
      'limit': limit.toString(),
      if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
    };
    final json = await _apiClient.get('/activity/history', queryParameters: qp);
    return ActivityHistoryPageModel.fromJson(json);
  }
}
