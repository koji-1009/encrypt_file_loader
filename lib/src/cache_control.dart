import 'dart:io' show HttpDate, HttpException;
import 'dart:math' show max;

final _deltaSeconds = RegExp(r'^[0-9]+$');

/// Returns when a response with [headers], received at [now], expires, or
/// `null` if its headers give no lifetime.
///
/// [headers] are those of package:http: lower-case names, and the values of a
/// repeated header joined with commas.
///
/// As RFC 9111 specifies for a private cache:
/// * `no-store` and `no-cache` make the response expire at once.
/// * `max-age`, less the `Age` of the response, takes precedence over
///   `Expires`.
/// * An `Expires` that isn't a valid HTTP date makes the response expire at
///   once.
DateTime? expiresAtFromHeaders(Map<String, String> headers, DateTime now) {
  final directives = _directives(headers['cache-control']);
  if (directives.containsKey('no-store') ||
      directives.containsKey('no-cache')) {
    return now;
  }

  final maxAge = _seconds(directives['max-age']);
  if (maxAge != null) {
    final age = _seconds(headers['age']) ?? 0;
    return now.add(Duration(seconds: max(0, maxAge - age)));
  }

  final expires = headers['expires'];
  if (expires == null) {
    return null;
  }
  try {
    return HttpDate.parse(expires);
  } on HttpException {
    return now;
  }
}

/// The directives of a `Cache-Control` value, by lower-case name, with their
/// arguments unquoted.
Map<String, String?> _directives(String? value) {
  final directives = <String, String?>{};
  for (final directive in value?.split(',') ?? const <String>[]) {
    final separator = directive.indexOf('=');
    final name = (separator < 0 ? directive : directive.substring(0, separator))
        .trim()
        .toLowerCase();
    if (name.isEmpty) {
      continue;
    }
    final argument = separator < 0
        ? null
        : directive.substring(separator + 1).trim().replaceAll('"', '');
    directives.putIfAbsent(name, () => argument);
  }
  return directives;
}

/// The greatest delta-seconds: RFC 9111 specifies that a greater value, or one
/// that can't be represented, counts as 2^31, which keeps the expiry within the
/// range of [DateTime].
const _maxSeconds = 2147483648;

int? _seconds(String? value) {
  if (value == null || !_deltaSeconds.hasMatch(value.trim())) {
    return null;
  }
  final seconds = int.tryParse(value.trim());
  return seconds == null || seconds > _maxSeconds ? _maxSeconds : seconds;
}
