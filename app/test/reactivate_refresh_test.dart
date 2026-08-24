import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/core/api_client.dart';
import 'package:payrozgar/core/providers.dart';
import 'package:payrozgar/core/token_store.dart';
import 'package:payrozgar/features/employees/employee_controller.dart';

/// Reactivate is reachable only from the "show deactivated" list — the (true)
/// family instance — while Attendance and Adjustments read (false). Invalidating
/// only the instance the button was pressed on leaves the roster the rest of the
/// app reads stale, and an employee missing from the attendance roster is PAID
/// under the monthly deduction model, because unmarked days are paid days. So
/// this is a money bug wearing a caching costume.
void main() {
  test('reactivating refreshes the active-employee list the rest of the app reads', () async {
    final backend = _FakeBackend();
    final container = ProviderContainer(
      overrides: [
        tokenStoreProvider.overrideWithValue(_FakeStore()),
        apiClientProvider.overrideWith((ref) {
          final client = ApiClient(
            baseUrl: 'http://test',
            store: ref.watch(tokenStoreProvider),
          );
          client.dio.httpClientAdapter = backend;
          return client;
        }),
      ],
    );
    addTearDown(container.dispose);

    // Both lists are being watched, exactly as the running app watches them:
    // Attendance/Adjustments hold (false), the Staff filter view holds (true).
    final activeSub = container.listen(
      employeeListControllerProvider(false),
      (_, _) {},
    );
    final allSub = container.listen(
      employeeListControllerProvider(true),
      (_, _) {},
    );

    expect(
      (await container.read(employeeListControllerProvider(false).future))
          .map((e) => e.name),
      ['Ravi'],
      reason: 'Amit starts deactivated, so he is off the active roster',
    );
    await container.read(employeeListControllerProvider(true).future);

    await container
        .read(employeeListControllerProvider(true).notifier)
        .reactivate(2);

    expect(
      (await container.read(employeeListControllerProvider(false).future))
          .map((e) => e.name),
      containsAll(<String>['Ravi', 'Amit']),
      reason:
          'Amit is active again, so he must appear on the roster Attendance '
          'reads — otherwise he is unmarked, and unmarked means paid',
    );

    activeSub.close();
    allSub.close();
  });
}

class _FakeStore implements TokenStore {
  @override
  Future<({String? access, String? refresh})> read() async =>
      (access: 'a', refresh: 'r');

  @override
  Future<void> save(String accessToken, String refreshToken) async {}

  @override
  Future<void> clear() async {}
}

class _FakeBackend implements HttpClientAdapter {
  bool amitActive = false;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    if (options.path == '/employees/2/reactivate') {
      amitActive = true;
      return _json(200, _employee(2, 'Amit', isActive: true));
    }
    final includeInactive = options.queryParameters['include_inactive'] == true;
    return _jsonList(200, [
      _employee(1, 'Ravi', isActive: true),
      if (includeInactive || amitActive)
        _employee(2, 'Amit', isActive: amitActive),
    ]);
  }
}

Map<String, dynamic> _employee(int id, String name, {required bool isActive}) =>
    {
      'id': id,
      'name': name,
      'phone': null,
      'designation': null,
      'joining_date': '2026-01-01',
      'salary_type': 'monthly',
      'salary_amount_paise': 1500000,
      'ot_mode': 'flat',
      'ot_rate_paise': 8000,
      'ot_multiplier': '1.00',
      'is_active': isActive,
      'has_login': false,
    };

ResponseBody _json(int status, Map<String, dynamic> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );

ResponseBody _jsonList(int status, List<Map<String, dynamic>> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
