import 'dart:convert';
import 'dart:io' show HeaderValue, HttpException;

/// An RFC 8187 `ext-value`: a charset, a language, and a value made of ASCII
/// characters and valid percent escapes, which [Uri] decodes without throwing
/// an [ArgumentError].
final _extendedValue = RegExp(
  r"^([^']*)'[^']*'((?:[^%\x80-￿]|%[0-9A-Fa-f]{2})*)$",
);

final _pathSeparator = RegExp(r'[/\\]');

/// Returns the file name that the `Content-Disposition` header [value] gives,
/// or `null` if it gives none.
///
/// As RFC 6266 specifies, `filename*` takes precedence over `filename`, and
/// only the last component of a path is used.
String? filenameFromContentDisposition(String value) {
  final Map<String, String?> parameters;
  try {
    parameters = HeaderValue.parse(value).parameters;
  } on HttpException {
    return null;
  }
  final extended = parameters['filename*'];
  final decoded = extended == null ? null : _decodeExtendedValue(extended);
  return lastPathComponent(decoded) ??
      lastPathComponent(parameters['filename']);
}

String? _decodeExtendedValue(String value) {
  final match = _extendedValue.firstMatch(value);
  final encoding = Encoding.getByName(match?[1]);
  if (match == null || encoding == null) {
    return null;
  }
  try {
    // In an ext-value, `+` is a plus sign, not a space as in a query.
    return Uri.decodeQueryComponent(
      match[2]!.replaceAll('+', '%2B'),
      encoding: encoding,
    );
  } on FormatException {
    return null;
  }
}

/// The part of [path] after its last `/` or `\`, without surrounding white
/// space, or `null` if that is empty, `.` or `..`.
String? lastPathComponent(String? path) {
  if (path == null) {
    return null;
  }
  final component = path.substring(path.lastIndexOf(_pathSeparator) + 1).trim();
  return switch (component) {
    '' || '.' || '..' => null,
    _ => component,
  };
}
