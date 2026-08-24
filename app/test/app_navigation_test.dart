import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/core/api_client.dart';
import 'package:payrozgar/core/providers.dart';
import 'package:payrozgar/core/token_store.dart';
import 'package:payrozgar/main.dart';

/// Drives the real app — real router, real shell, real screens — through the
/// owner's actual tap path, because both of these bugs only appear when a
/// screen is left and returned to. A provider-level test cannot see them.
void main() {
  testWidgets(
    'an employee added on the Staff tab is on the Attendance tab when the '
    'owner navigates back — an unmarked employee is PAID',
    (tester) async {
      final backend = _FakeBackend();
      await tester.pumpWidget(_app(backend));
      await tester.pumpAndSettle();
      expect(find.text('Dashboard'), findsOneWidget);

      await _tapTab(tester, 'Attendance');
      expect(find.text('Ravi'), findsOneWidget);
      expect(find.text('Amit'), findsNothing);

      await _tapTab(tester, 'Staff');
      await tester.tap(find.byIcon(Icons.add));
      await tester.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Amit'); // Name
      await tester.enterText(fields.at(3), '9000'); // Monthly salary
      // The rest of the form is below the fold in a lazy ListView.
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      await tester.enterText(fields.last, '80'); // OT rate per hour
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create employee'));
      await tester.pumpAndSettle();
      expect(backend.employees.length, 2);

      await _tapTab(tester, 'Attendance');
      expect(find.text('Amit'), findsOneWidget);
    },
  );

  testWidgets(
    'the payroll total is refetched when the owner comes back to the tab, '
    'not served from the figures it held before the month was edited',
    (tester) async {
      final backend = _FakeBackend();
      await tester.pumpWidget(_app(backend));
      await tester.pumpAndSettle();

      await _tapTab(tester, 'Payroll');
      expect(find.text('₹10,000'), findsOneWidget);
      expect(backend.periodCalls, 1);

      // The owner marks an absence on another tab; the backend's total moves.
      await _tapTab(tester, 'Attendance');
      backend.totalNetPaise = 900000;

      await _tapTab(tester, 'Payroll');
      expect(backend.periodCalls, 2);
      expect(find.text('₹9,000'), findsOneWidget);
    },
  );
}

Widget _app(_FakeBackend backend) => ProviderScope(
  overrides: [
    tokenStoreProvider.overrideWithValue(_OwnerTokenStore()),
    apiClientProvider.overrideWith(
      (ref) => ApiClient(
        baseUrl: 'http://test',
        store: ref.watch(tokenStoreProvider),
      )..dio.httpClientAdapter = backend,
    ),
  ],
  child: const PayRozgarApp(),
);

Future<void> _tapTab(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(NavigationDestination, label));
  await tester.pumpAndSettle();
}

class _FakeBackend implements HttpClientAdapter {
  final List<Map<String, dynamic>> employees = [_employeeJson(1, 'Ravi')];
  int totalNetPaise = 1000000;
  int periodCalls = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    final path = options.path;
    if (path == '/employees' && options.method == 'POST') {
      final body = options.data as Map<String, dynamic>;
      final created = _employeeJson(
        employees.length + 1,
        body['name'] as String,
      );
      employees.add(created);
      return _json(200, created);
    }
    if (path == '/employees') return _jsonList(200, employees);
    if (path == '/attendance') return _jsonList(200, const []);
    if (path == '/business') {
      return _json(200, {
        'id': 1,
        'name': 'Sharma Stores',
        'category': 'kirana',
        'phone': '9000000000',
        'address': null,
        'normal_hours_per_day': 8,
        'recovery_email': null,
      });
    }
    if (path.startsWith('/payroll/')) {
      periodCalls++;
      return _json(200, {
        'year': 2026,
        'month': 8,
        'status': 'draft',
        'fully_paid': false,
        'total_net_paise': totalNetPaise,
        'items': const [],
      });
    }
    if (path == '/dashboard') {
      return _json(200, {
        'total_payable_paise': totalNetPaise,
        'active_staff': employees.length,
        'marked_today': 0,
        'last_finalized_year': null,
        'last_finalized_month': null,
        'last_finalized_unpaid_count': 0,
        'last_finalized_unpaid_paise': 0,
      });
    }
    return _json(404, {'code': 'not_found', 'message': path, 'detail': {}});
  }
}

Map<String, dynamic> _employeeJson(int id, String name) => {
  'id': id,
  'name': name,
  'phone': null,
  'designation': null,
  'joining_date': '2026-01-01',
  'salary_type': 'monthly',
  'salary_amount_paise': 1000000,
  'ot_mode': 'flat',
  'ot_rate_paise': 8000,
  'ot_multiplier': '1.00',
  'is_active': true,
  'has_login': false,
};

/// Already signed in as an owner: the role claim is all AuthController reads.
class _OwnerTokenStore implements TokenStore {
  static final _access =
      'x.${base64Url.encode(utf8.encode(jsonEncode({'role': 'owner'})))}.y';

  @override
  Future<({String? access, String? refresh})> read() async =>
      (access: _access, refresh: 'refresh-1');

  @override
  Future<void> save(String accessToken, String refreshToken) async {}

  @override
  Future<void> clear() async {}
}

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
