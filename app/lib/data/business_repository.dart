import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import '../models/business.dart';
import '../models/dashboard.dart';

final businessRepositoryProvider = Provider(
  (ref) => BusinessRepository(ref.watch(apiClientProvider)),
);

class BusinessRepository {
  BusinessRepository(this._api);
  final ApiClient _api;

  Future<Business> get() async =>
      Business.fromJson(await _api.get('/business') as Map<String, dynamic>);

  Future<Business> update(Map<String, dynamic> changes) async =>
      Business.fromJson(
        await _api.patch('/business', body: changes) as Map<String, dynamic>,
      );

  Future<Dashboard> dashboard() async =>
      Dashboard.fromJson(await _api.get('/dashboard') as Map<String, dynamic>);
}
