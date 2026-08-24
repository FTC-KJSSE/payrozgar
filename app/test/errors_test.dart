import 'package:flutter_test/flutter_test.dart';
import 'package:payrozgar/core/errors.dart';

void main() {
  test('maps a known code to its own copy', () {
    expect(
      messageForCode('bad_credentials'),
      'Wrong phone number or password.',
    );
  });

  test('a known code never leaks the server message', () {
    expect(
      messageForCode('period_finalized', fallback: 'raw server text'),
      isNot(contains('raw server text')),
    );
  });

  test('falls back to the server message for an unknown code', () {
    expect(
      messageForCode('some_new_code', fallback: 'Server said this.'),
      'Server said this.',
    );
  });

  test('falls back to a generic message when there is nothing else', () {
    expect(messageForCode('some_new_code'), isNotEmpty);
  });

  test('every code the backend can emit has copy', () {
    // Kept in sync by hand with the backend's AppError call sites. A code
    // missing here degrades to the server's own wording, which is English-only
    // and written for developers.
    for (final code in backendErrorCodes) {
      expect(
        errorMessages.containsKey(code),
        isTrue,
        reason: 'no copy for $code',
      );
    }
  });

  test(
    'ApiException.userMessage prefers known copy over the server message',
    () {
      final exception = ApiException(
        code: 'bad_credentials',
        message: 'raw server text',
        status: 401,
      );
      expect(exception.userMessage, 'Wrong phone number or password.');
    },
  );

  test('ApiException.userMessage falls back to the server message for an unknown code', () {
    final exception = ApiException(
      code: 'some_new_code',
      message: 'Server said this.',
      status: 500,
    );
    expect(exception.userMessage, 'Server said this.');
  });
}
