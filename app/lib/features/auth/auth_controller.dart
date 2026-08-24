import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../models/token_pair.dart';

/// Signed-out is a state, not an error: the app opens here on first run.
sealed class AuthState {
  const AuthState();
}

class SignedOut extends AuthState {
  const SignedOut();
}

class SignedIn extends AuthState {
  const SignedIn(this.role);

  /// 'owner' | 'employee'
  final String role;

  bool get isOwner => role == 'owner';
}

final authControllerProvider = AsyncNotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

class AuthController extends AsyncNotifier<AuthState> {
  @override
  Future<AuthState> build() async {
    final tokens = await ref.read(tokenStoreProvider).read();
    if (tokens.access == null || tokens.refresh == null) {
      return const SignedOut();
    }

    // The access token's `role` claim is emitted by the backend "for the
    // client's convenience only" (app/core/security.py) — never trusted for
    // authorization there, only used here to pick a shell. Decoding it
    // client-side means build() needs no network round trip and works
    // identically whether the access token is still fresh or already
    // expired: an expired access token still decodes fine (we don't check
    // `exp` or the signature, we just aren't allowed to act on stale claims
    // for anything security-sensitive, and picking a UI shell isn't that).
    // If the access token later turns out unusable, the very first API call
    // from that shell 401s, ApiClient transparently refreshes it, and if the
    // refresh token is also dead, ApiClient's onSessionExpired callback
    // calls forceSignOut() and the router bounces to /login. That path is
    // already built and tested (Task 5); this just avoids re-deriving it
    // here as a redundant probe request.
    final role = _roleFromAccessToken(tokens.access!);
    if (role == null) {
      await ref.read(tokenStoreProvider).clear();
      return const SignedOut();
    }
    return SignedIn(role);
  }

  Future<void> login(String phone, String password) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final body = await ref
          .read(apiClientProvider)
          .post(
            '/auth/login',
            body: {'phone': phone, 'password': password},
            skipAuth: true,
          );
      final tokens = TokenPair.fromJson(body as Map<String, dynamic>);
      await ref
          .read(tokenStoreProvider)
          .save(tokens.accessToken, tokens.refreshToken);
      _resetSessionCaches();
      return SignedIn(tokens.role);
    });
  }

  Future<void> registerBusiness({
    required String businessName,
    required String category,
    required String ownerPhone,
    required String password,
    String? address,
  }) async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() async {
      final body = await ref
          .read(apiClientProvider)
          .post(
            '/auth/register-business',
            skipAuth: true,
            body: {
              'business_name': businessName,
              'category': category,
              'owner_phone': ownerPhone,
              'password': password,
              if (address != null && address.isNotEmpty) 'address': address,
            },
          );
      final tokens = TokenPair.fromJson(body as Map<String, dynamic>);
      await ref
          .read(tokenStoreProvider)
          .save(tokens.accessToken, tokens.refreshToken);
      _resetSessionCaches();
      return SignedIn(tokens.role);
    });
  }

  Future<void> signOut() async {
    await ref.read(tokenStoreProvider).clear();
    _resetSessionCaches();
    state = const AsyncData(SignedOut());
  }

  /// Called by ApiClient when a refresh fails: the session is already gone.
  void forceSignOut() {
    _resetSessionCaches();
    state = const AsyncData(SignedOut());
  }

  /// Drops every cached response belonging to the session that is ending.
  ///
  /// This app runs on a shared counter phone, so the next person to sign in
  /// must never be shown the previous person's pay. Every repository watches
  /// [apiClientProvider] and every controller watches its repository, so
  /// invalidating that one provider tears the whole cache down at the root
  /// rather than needing an autoDispose on each of the nine data providers
  /// (which would still cache for as long as a screen stayed mounted).
  void _resetSessionCaches() => ref.invalidate(apiClientProvider);
}

/// Reads the `role` claim out of a JWT's payload without verifying the
/// signature or expiry — this is a UI convenience read only, exactly what
/// the backend documents the claim for. Returns null for anything malformed.
String? _roleFromAccessToken(String token) {
  try {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    final normalized = base64Url.normalize(parts[1]);
    final payload = jsonDecode(
      utf8.decode(base64Url.decode(normalized)),
    ) as Map<String, dynamic>;
    return payload['role'] as String?;
  } catch (_) {
    return null;
  }
}
