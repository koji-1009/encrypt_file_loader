import 'package:encrypt_file_loader/src/cache_control.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 10, 12);

  DateTime? expiresAt(Map<String, String> headers) =>
      expiresAtFromHeaders(headers, now);

  test('a response without a lifetime never expires', () {
    expect(expiresAt({}), isNull);
    expect(expiresAt({'cache-control': 'public, , private'}), isNull);
  });

  test('no-store and no-cache, in any case, expire at once', () {
    for (final value in [
      'no-store',
      'no-cache',
      'No-Cache',
      'max-age=60, no-store',
      'no-cache="set-cookie"',
    ]) {
      expect(
        expiresAt({
          'cache-control': value,
          'expires': 'Fri, 11 Dec 2026 12:00:00 GMT',
        }),
        now,
        reason: value,
      );
    }
  });

  test('max-age, less Age, gives the lifetime', () {
    final lifetimes = {
      {'cache-control': 'max-age=60'}: 60,
      {'cache-control': 'public, MAX-AGE = "60"'}: 60,
      {'cache-control': 'max-age=60', 'age': '10'}: 50,
      {'cache-control': 'max-age=60', 'age': '100'}: 0,
      {'cache-control': 'max-age=60', 'age': 'soon'}: 60,
      {'cache-control': 'max-age=10, max-age=20'}: 10,
      // RFC 9111 counts a greater or unrepresentable delta-seconds as 2^31.
      {'cache-control': 'max-age=10000000000000'}: 2147483648,
      {'cache-control': 'max-age=99999999999999999999'}: 2147483648,
      {
        'cache-control': 'max-age=99999999999999999999',
        'age': '99999999999999999999',
      }: 0,
    };
    for (final MapEntry(key: headers, value: seconds) in lifetimes.entries) {
      expect(
        expiresAt(headers),
        now.add(Duration(seconds: seconds)),
        reason: '$headers',
      );
    }
  });

  test('max-age takes precedence over Expires', () {
    expect(
      expiresAt({
        'cache-control': 'max-age=60',
        'expires': 'Fri, 11 Dec 2026 12:00:00 GMT',
      }),
      now.add(const Duration(seconds: 60)),
    );
  });

  test('without a valid max-age, Expires gives the expiry, and an invalid '
      'Expires expires at once', () {
    for (final cacheControl in [
      null,
      'max-age=-1',
      'max-age=soon',
      'max-age',
    ]) {
      final headers = {'cache-control': ?cacheControl};
      expect(
        expiresAt({...headers, 'expires': 'Fri, 11 Dec 2026 12:00:00 GMT'}),
        DateTime.utc(2026, 12, 11, 12),
        reason: cacheControl,
      );
      expect(
        expiresAt({...headers, 'expires': '0'}),
        now,
        reason: cacheControl,
      );
      expect(expiresAt(headers), isNull, reason: cacheControl);
    }
  });
}
