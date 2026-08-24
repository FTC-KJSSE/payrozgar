import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// An interface so tests can substitute an in-memory store; the keychain is
/// not available in a unit test process.
abstract class TokenStore {
  Future<({String? access, String? refresh})> read();
  Future<void> save(String accessToken, String refreshToken);
  Future<void> clear();
}

class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _accessKey = 'access_token';
  static const _refreshKey = 'refresh_token';

  @override
  Future<({String? access, String? refresh})> read() async => (
    access: await _storage.read(key: _accessKey),
    refresh: await _storage.read(key: _refreshKey),
  );

  @override
  Future<void> save(String accessToken, String refreshToken) async {
    await _storage.write(key: _accessKey, value: accessToken);
    await _storage.write(key: _refreshKey, value: refreshToken);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: _accessKey);
    await _storage.delete(key: _refreshKey);
  }
}
