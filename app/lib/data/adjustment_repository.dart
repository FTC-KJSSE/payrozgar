import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import '../models/adjustment.dart';

final adjustmentRepositoryProvider = Provider(
  (ref) => AdjustmentRepository(ref.watch(apiClientProvider)),
);

class AdjustmentRepository {
  AdjustmentRepository(this._api);
  final ApiClient _api;

  Future<List<Adjustment>> list({String? month, int? employeeId}) async {
    final query = <String, dynamic>{
      'month': ?month,
      'employee_id': ?employeeId,
    };
    final body = await _api.get(
      '/adjustments',
      query: query.isEmpty ? null : query,
    );
    return (body as List)
        .map((e) => Adjustment.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Adjustment> create(Map<String, dynamic> payload) async =>
      Adjustment.fromJson(
        await _api.post('/adjustments', body: payload) as Map<String, dynamic>,
      );

  Future<void> remove(int id) => _api.delete('/adjustments/$id');
}
