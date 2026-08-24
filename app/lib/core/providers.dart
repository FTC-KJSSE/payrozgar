import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/auth/auth_controller.dart';
import 'api_client.dart';
import 'token_store.dart';

/// 10.0.2.2 is the Android emulator's alias for the host's localhost; a
/// physical device on the same LAN needs a real override in main(). The web
/// build runs in the same browser as the backend during development, so it
/// talks to localhost directly rather than through the emulator alias.
/// The API origin. Override at build time with
/// `--dart-define=PAYROZGAR_API=https://api.example.com`; a release build must
/// always be given an https origin, since the defaults below are plain HTTP
/// development hosts.
///
/// Defaults, when nothing is defined: `10.0.2.2` is how the Android emulator
/// reaches the host machine's localhost, and a browser reaches it directly. A
/// physical device on the same network needs the host's LAN IP passed in.
const _apiOverride = String.fromEnvironment('PAYROZGAR_API');

final baseUrlProvider = Provider<String>(
  (ref) => _apiOverride.isNotEmpty
      ? _apiOverride
      : (kIsWeb ? 'http://localhost:8000' : 'http://10.0.2.2:8000'),
);

final tokenStoreProvider = Provider<TokenStore>((ref) => SecureTokenStore());

final apiClientProvider = Provider<ApiClient>((ref) {
  return ApiClient(
    baseUrl: ref.watch(baseUrlProvider),
    store: ref.watch(tokenStoreProvider),
    onSessionExpired: () =>
        ref.read(authControllerProvider.notifier).forceSignOut(),
  );
});
