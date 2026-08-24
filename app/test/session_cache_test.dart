import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:payrozgar/core/api_client.dart';
import 'package:payrozgar/core/providers.dart';
import 'package:payrozgar/core/token_store.dart';
import 'package:payrozgar/features/auth/auth_controller.dart';
import 'package:payrozgar/features/employees/employee_controller.dart';
import 'package:payrozgar/features/me/profile_screen.dart';
import 'package:payrozgar/features/settings/settings_screen.dart';

/// PayRozgar runs on a shared counter phone. When Ravi signs out and Sunita
/// signs in, every cached response from Ravi's session must be gone — not
/// re-rendered from a provider that was never disposed.
void main() {
  test('signing out drops every cached response, so the next user sees their '
      'own data and not the previous session\'s', () async {
    final backend = _FakeBackend();
    final container = _containerFor(backend);
    addTearDown(container.dispose);

    expect((await container.read(myProfileProvider.future)).name, 'Ravi');
    expect(
      (await container.read(employeeListControllerProvider(false).future))
          .single
          .name,
      'Ravi',
    );
    expect((await container.read(businessProvider.future)).name, "Ravi's");
    final callsAsRavi = backend.calls;

    await container.read(authControllerProvider.notifier).signOut();
    backend.user = 'Sunita';

    expect((await container.read(myProfileProvider.future)).name, 'Sunita');
    expect(
      (await container.read(employeeListControllerProvider(false).future))
          .single
          .name,
      'Sunita',
    );
    expect((await container.read(businessProvider.future)).name, "Sunita's");
    // Not served from the previous session's cache: the second user's
    // screens actually went back to the server.
    expect(backend.calls, callsAsRavi * 2);
  });

  test(
    'logging in as a different user drops the first user\'s cache',
    () async {
      final backend = _FakeBackend();
      final container = _containerFor(backend);
      addTearDown(container.dispose);

      expect((await container.read(myProfileProvider.future)).name, 'Ravi');

      backend.user = 'Sunita';
      await container
          .read(authControllerProvider.notifier)
          .login('9000000000', 'secret');

      expect((await container.read(myProfileProvider.future)).name, 'Sunita');
    },
  );
}

ProviderContainer _containerFor(_FakeBackend backend) => ProviderContainer(
  overrides: [
    tokenStoreProvider.overrideWithValue(_FakeTokenStore()),
    // The real provider's body is not what is under test here; the cascade
    // from invalidating it is. Overriding it lets the fake adapter be
    // installed on each freshly built client.
    apiClientProvider.overrideWith(
      (ref) => ApiClient(
        baseUrl: 'http://test',
        store: ref.watch(tokenStoreProvider),
      )..dio.httpClientAdapter = backend,
    ),
  ],
);

/// Answers as whichever user is currently signed in, and counts requests so a
/// cache hit is distinguishable from a real fetch.
class _FakeBackend implements HttpClientAdapter {
  String user = 'Ravi';
  int calls = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async {
    calls++;
    final path = options.path;
    if (path.endsWith('/auth/login')) {
      calls--; // the login round trip is not a cached-data read
      return _json(200, {
        'access_token': 'access-$user',
        'refresh_token': 'refresh-$user',
        'role': 'owner',
      });
    }
    if (path.endsWith('/me')) return _json(200, _employeeJson(user));
    if (path.endsWith('/employees')) {
      return _jsonList(200, [_employeeJson(user)]);
    }
    if (path.endsWith('/business')) {
      return _json(200, {
        'id': 1,
        'name': "$user's",
        'category': 'kirana',
        'phone': '9000000000',
        'address': null,
        'normal_hours_per_day': 8,
        'recovery_email': null,
      });
    }
    return _json(404, {'code': 'not_found', 'message': path, 'detail': {}});
  }
}

Map<String, dynamic> _employeeJson(String name) => {
  'id': 1,
  'name': name,
  'phone': null,
  'designation': null,
  'joining_date': '2026-01-01',
  'salary_type': 'monthly',
  'salary_amount_paise': 1500000,
  'ot_mode': 'flat',
  'ot_rate_paise': 8000,
  'ot_multiplier': '1.00',
  'is_active': true,
  'has_login': false,
};

class _FakeTokenStore implements TokenStore {
  String? access;
  String? refresh;

  @override
  Future<({String? access, String? refresh})> read() async =>
      (access: access, refresh: refresh);

  @override
  Future<void> save(String accessToken, String refreshToken) async {
    access = accessToken;
    refresh = refreshToken;
  }

  @override
  Future<void> clear() async {
    access = null;
    refresh = null;
  }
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
