import 'dart:convert';

/// One parameter of a `Content-Disposition` header: its name, then either a
/// quoted string or a token as its value.
final _parameter = RegExp(
  r''';\s*([^\s;=]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^\s;]*))''',
);

final _quotedPair = RegExp(r'\\(.)');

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
  String? extended;
  String? plain;
  for (final match in _parameter.allMatches(value)) {
    final quoted = match[2];
    final parameter = quoted == null
        ? match[3]!
        : quoted.replaceAllMapped(_quotedPair, (pair) => pair[1]!);
    switch (match[1]!.toLowerCase()) {
      case 'filename*':
        extended ??= _decodeExtendedValue(parameter);
      case 'filename':
        plain ??= parameter;
    }
  }
  return _lastPathComponent(extended) ?? _lastPathComponent(plain);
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
/// space, or `null` if that is empty.
String? _lastPathComponent(String? path) {
  if (path == null) {
    return null;
  }
  final component = path.substring(path.lastIndexOf(_pathSeparator) + 1).trim();
  return component.isEmpty ? null : component;
}
