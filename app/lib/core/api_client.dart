import 'dart:async';

import 'package:dio/dio.dart';

import 'errors.dart';
import 'token_store.dart';

/// Called when the session cannot be recovered, so the app can route to login.
typedef SessionExpiredCallback = void Function();

class ApiClient {
  ApiClient({
    required String baseUrl,
    required TokenStore store,
    this.onSessionExpired,
    // ignore: prefer_initializing_formals
  }) : _store = store,
       dio = Dio(
         BaseOptions(
           baseUrl: baseUrl,
           connectTimeout: const Duration(seconds: 10),
           receiveTimeout: const Duration(seconds: 20),
           // Never throw on status: every response is inspected here so the
           // error shape is decoded in exactly one place.
           validateStatus: (_) => true,
         ),
       ) {
    dio.interceptors.add(InterceptorsWrapper(onRequest: _attachToken));
  }

  final Dio dio;
  final TokenStore _store;
  final SessionExpiredCallback? onSessionExpired;

  /// Guards the refresh so N concurrent 401s produce ONE refresh call. Burning
  /// a second refresh token invalidates the first one's result and logs the
  /// user out on their next request.
  Future<bool>? _refreshInFlight;

  Future<void> _attachToken(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.extra['skipAuth'] != true) {
      final tokens = await _store.read();
      if (tokens.access != null) {
        options.headers['Authorization'] = 'Bearer ${tokens.access}';
      }
    }
    handler.next(options);
  }

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) =>
      _send('GET', path, query: query);

  Future<dynamic> post(String path, {Object? body, bool skipAuth = false}) =>
      _send('POST', path, body: body, skipAuth: skipAuth);

  Future<dynamic> patch(String path, {Object? body}) =>
      _send('PATCH', path, body: body);

  Future<dynamic> put(String path, {Object? body}) =>
      _send('PUT', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  Future<dynamic> _send(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    bool skipAuth = false,
    bool isRetry = false,
  }) async {
    final response = await dio.request<dynamic>(
      path,
      data: body,
      queryParameters: query,
      options: Options(method: method, extra: {'skipAuth': skipAuth}),
    );

    if (response.statusCode != null &&
        response.statusCode! >= 200 &&
        response.statusCode! < 300) {
      return response.data;
    }

    final error = _toException(response);

    // Only an expired/invalid access token is recoverable. account_disabled,
    // unauthorized and forbidden are decisions, not staleness.
    final recoverable =
        error.status == 401 && error.code == 'invalid_token' && !skipAuth;
    if (recoverable && !isRetry) {
      final refreshed = await _refreshOnce();
      if (refreshed) {
        return _send(
          method,
          path,
          body: body,
          query: query,
          skipAuth: skipAuth,
          isRetry: true,
        );
      }
    }

    throw error;
  }

  Future<bool> _refreshOnce() {
    return _refreshInFlight ??= _doRefresh().whenComplete(() {
      _refreshInFlight = null;
    });
  }

  Future<bool> _doRefresh() async {
    final tokens = await _store.read();
    if (tokens.refresh == null) {
      await _endSession();
      return false;
    }

    final response = await dio.post<dynamic>(
      '/auth/refresh',
      data: {'refresh_token': tokens.refresh},
      options: Options(extra: {'skipAuth': true}),
    );

    final status = response.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      await _endSession();
      return false;
    }

    // The session may have ended while this request was in flight: a sign-out
    // clears the store, and a concurrent refresh replaces it. Writing the new
    // pair regardless would put a live session back into secure storage that
    // nobody signed in to — the next cold start would decode its role claim
    // and let the previous user straight back in with no password.
    final current = await _store.read();
    if (current.refresh != tokens.refresh) return false;

    final data = response.data as Map<String, dynamic>;
    await _store.save(
      data['access_token'] as String,
      data['refresh_token'] as String,
    );
    return true;
  }

  Future<void> _endSession() async {
    await _store.clear();
    onSessionExpired?.call();
  }

  ApiException _toException(Response<dynamic> response) {
    final status = response.statusCode ?? 0;
    final data = response.data;
    if (data is! Map<String, dynamic>) {
      return ApiException(
        code: 'network_error',
        message: 'Could not reach the server.',
        status: status,
      );
    }
    return ApiException(
      code: data['code'] as String? ?? 'unknown',
      message: data['message'] as String? ?? '',
      status: status,
      fields: _fieldsFrom(data['detail']),
    );
  }

  /// Turns the backend's `detail.fields` list into a field -> message map the
  /// forms can index by name.
  Map<String, String> _fieldsFrom(Object? detail) {
    if (detail is! Map<String, dynamic>) return const {};
    final fields = detail['fields'];
    if (fields is! List) return const {};
    final result = <String, String>{};
    for (final entry in fields) {
      if (entry is! Map) continue;
      final loc = entry['loc'];
      final name = loc is List && loc.isNotEmpty ? loc.last.toString() : null;
      if (name != null) result[name] = entry['msg']?.toString() ?? '';
    }
    return result;
  }
}
