import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import '../models/employee.dart';

final employeeRepositoryProvider = Provider(
  (ref) => EmployeeRepository(ref.watch(apiClientProvider)),
);

class EmployeeRepository {
  EmployeeRepository(this._api);
  final ApiClient _api;

  Future<List<Employee>> list({bool includeInactive = false}) async {
    final body = await _api.get(
      '/employees',
      query: includeInactive ? {'include_inactive': true} : null,
    );
    return (body as List)
        .map((e) => Employee.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<Employee> get(int id) async => Employee.fromJson(
    await _api.get('/employees/$id') as Map<String, dynamic>,
  );

  Future<Employee> create(Map<String, dynamic> payload) async =>
      Employee.fromJson(
        await _api.post('/employees', body: payload) as Map<String, dynamic>,
      );

  /// Send only the fields that changed. The backend rejects unknown fields with
  /// a 422 rather than ignoring them, and requires salary_amount_paise whenever
  /// salary_type changes.
  Future<Employee> update(int id, Map<String, dynamic> changes) async =>
      Employee.fromJson(
        await _api.patch('/employees/$id', body: changes)
            as Map<String, dynamic>,
      );

  Future<Employee> deactivate(int id) async => Employee.fromJson(
    await _api.post('/employees/$id/deactivate') as Map<String, dynamic>,
  );

  Future<Employee> reactivate(int id) async => Employee.fromJson(
    await _api.post('/employees/$id/reactivate') as Map<String, dynamic>,
  );

  Future<void> createLogin(int id, String phone, String password) => _api.post(
    '/employees/$id/account',
    body: {'phone': phone, 'password': password},
  );

  Future<void> resetPassword(int id, String password) => _api.post(
    '/employees/$id/account/reset-password',
    body: {'password': password},
  );
}
