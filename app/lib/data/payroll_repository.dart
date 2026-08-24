import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/api_client.dart';
import '../core/providers.dart';
import '../models/converters.dart';
import '../models/payroll.dart';

final payrollRepositoryProvider = Provider(
  (ref) => PayrollRepository(ref.watch(apiClientProvider)),
);

class PayrollRepository {
  PayrollRepository(this._api);
  final ApiClient _api;

  Future<PayrollPeriod> period(int year, int month) async =>
      PayrollPeriod.fromJson(
        await _api.get('/payroll/$year/$month') as Map<String, dynamic>,
      );

  Future<PayrollPeriod> finalize(int year, int month) async =>
      PayrollPeriod.fromJson(
        await _api.post('/payroll/$year/$month/finalize')
            as Map<String, dynamic>,
      );

  Future<PayrollPeriod> reopen(int year, int month) async =>
      PayrollPeriod.fromJson(
        await _api.post('/payroll/$year/$month/reopen') as Map<String, dynamic>,
      );

  Future<PayrollLine> markPaid(
    int itemId, {
    required DateTime paidOn,
    String? method,
    String? reference,
  }) async => PayrollLine.fromJson(
    await _api.post(
      '/payroll/items/$itemId/pay',
      body: {
        'paid_on': dateToJson(paidOn),
        'method': ?method,
        'reference': ?reference,
      },
    ) as Map<String, dynamic>,
  );
}
