import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import '../models/attendance.dart';
import '../models/employee.dart';
import '../models/payroll.dart';

final meRepositoryProvider = Provider(
  (ref) => MeRepository(ref.watch(apiClientProvider)),
);

class MeRepository {
  MeRepository(this._api);
  final ApiClient _api;

  Future<Employee> profile() async =>
      Employee.fromJson(await _api.get('/me') as Map<String, dynamic>);

  Future<List<AttendanceRow>> attendance(String month) async {
    final body = await _api.get('/me/attendance', query: {'month': month});
    return (body as List)
        .map((e) => AttendanceRow.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<List<PayrollLine>> payslips() async {
    final body = await _api.get('/me/payslips');
    return (body as List)
        .map((e) => PayrollLine.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<PayrollLine> payslip(int itemId) async => PayrollLine.fromJson(
    await _api.get('/me/payslips/$itemId') as Map<String, dynamic>,
  );
}
