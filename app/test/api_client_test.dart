import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/core/api_client.dart';
import 'package:payrozgar/core/errors.dart';
import 'package:payrozgar/core/token_store.dart';

/// An in-memory TokenStore so tests never touch the keychain.
class FakeTokenStore implements TokenStore {
  FakeTokenStore({this.access = 'access-1', this.refresh = 'refresh-1'});
  String? access;
  String? refresh;
  int clearCount = 0;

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
    clearCount++;
  }
}

void main() {
  late FakeTokenStore store;
  late ApiClient client;
  late List<RequestOptions> seen;

  setUp(() {
    store = FakeTokenStore();
    seen = [];
    client = ApiClient(baseUrl: 'http://test', store: store);
  });

  test('attaches the access token as a bearer header', () async {
    client.dio.httpClientAdapter = _Adapter((options) {
      seen.add(options);
      return _json(200, {'ok': true});
    });

    await client.get('/dashboard');

    expect(seen.single.headers['Authorization'], 'Bearer access-1');
  });

  test('refreshes once on 401 invalid_token and replays the request', () async {
    var call = 0;
    client.dio.httpClientAdapter = _Adapter((options) {
      seen.add(options);
      if (options.path.endsWith('/auth/refresh')) {
        return _json(200, {
          'access_token': 'access-2',
          'refresh_token': 'refresh-2',
          'role': 'owner',
        });
      }
      call++;
      if (call == 1) {
        return _json(401, {
          'code': 'invalid_token',
          'message': 'expired',
          'detail': {},
        });
      }
      return _json(200, {'ok': true});
    });

    final body = await client.get('/dashboard');

    expect(body, {'ok': true});
    expect(store.access, 'access-2');
    // Original, refresh, replay — and the replay carries the NEW token.
    expect(seen.length, 3);
    expect(seen.last.headers['Authorization'], 'Bearer access-2');
  });

  test('a failed refresh clears the session exactly once and throws', () async {
    client.dio.httpClientAdapter = _Adapter((options) {
      if (options.path.endsWith('/auth/refresh')) {
        return _json(401, {
          'code': 'invalid_token',
          'message': 'nope',
          'detail': {},
        });
      }
      return _json(401, {
        'code': 'invalid_token',
        'message': 'expired',
        'detail': {},
      });
    });

    await expectLater(client.get('/dashboard'), throwsA(isA<ApiException>()));
    expect(store.clearCount, 1);
    expect(store.access, isNull);
  });

  test('a successful refresh that lands after sign-out does NOT write the new '
      'tokens back into the store', () async {
    // The counter phone case: the owner signs out while a refresh is in
    // flight. If the response is saved anyway, the next cold start decodes
    // the role claim out of it and signs the previous user back in with no
    // password.
    final gate = Completer<void>();
    client.dio.httpClientAdapter = _Adapter((options) async {
      if (options.path.endsWith('/auth/refresh')) {
        await gate.future;
        return _json(200, {
          'access_token': 'access-2',
          'refresh_token': 'refresh-2',
          'role': 'owner',
        });
      }
      return _json(401, {
        'code': 'invalid_token',
        'message': 'expired',
        'detail': {},
      });
    });

    final pending = client.get('/dashboard');
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await store.clear(); // sign-out lands mid-refresh
    gate.complete();

    await expectLater(pending, throwsA(isA<ApiException>()));
    expect(store.access, isNull);
    expect(store.refresh, isNull);
  });

  test('two concurrent 401s trigger only ONE refresh call', () async {
    var refreshCalls = 0;
    var firstAttempt = <String, bool>{};
    client.dio.httpClientAdapter = _Adapter((options) async {
      if (options.path.endsWith('/auth/refresh')) {
        refreshCalls++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return _json(200, {
          'access_token': 'access-2',
          'refresh_token': 'refresh-2',
          'role': 'owner',
        });
      }
      if (firstAttempt[options.path] != true) {
        firstAttempt[options.path] = true;
        return _json(401, {
          'code': 'invalid_token',
          'message': 'expired',
          'detail': {},
        });
      }
      return _json(200, {'ok': true});
    });

    await Future.wait([client.get('/a'), client.get('/b')]);

    // Burning two refresh tokens for one expiry logs the user out on the next
    // request, because the second refresh invalidates the first one's result.
    expect(refreshCalls, 1);
  });

  test('does not attempt refresh for a non-auth 401', () async {
    var refreshCalls = 0;
    client.dio.httpClientAdapter = _Adapter((options) {
      if (options.path.endsWith('/auth/refresh')) refreshCalls++;
      return _json(401, {
        'code': 'account_disabled',
        'message': 'off',
        'detail': {},
      });
    });

    await expectLater(client.get('/dashboard'), throwsA(isA<ApiException>()));
    expect(refreshCalls, 0);
  });

  test('surfaces the backend error shape as an ApiException', () async {
    client.dio.httpClientAdapter = _Adapter(
      (options) => _json(409, {
        'code': 'period_finalized',
        'message': 'Payroll for 2026-05 is finalized.',
        'detail': {},
      }),
    );

    try {
      await client.post('/adjustments', body: {});
      fail('expected ApiException');
    } on ApiException catch (error) {
      expect(error.code, 'period_finalized');
      expect(error.status, 409);
      expect(error.userMessage, contains('finalised'));
    }
  });

  test('lifts detail.fields out of a 422 for form-level errors', () async {
    client.dio.httpClientAdapter = _Adapter(
      (options) => _json(422, {
        'code': 'validation_error',
        'message': 'Please check the details you entered.',
        'detail': {
          'fields': [
            {
              'loc': ['body', 'password'],
              'msg': 'too short',
            },
          ],
        },
      }),
    );

    try {
      await client.post('/auth/login', body: {});
      fail('expected ApiException');
    } on ApiException catch (error) {
      expect(error.fields['password'], 'too short');
    }
  });
}

typedef _Handler = FutureOr<ResponseBody> Function(RequestOptions options);

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final _Handler handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? stream,
    Future<void>? cancelFuture,
  ) async => handler(options);
}

ResponseBody _json(int status, Map<String, dynamic> body) =>
    ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
