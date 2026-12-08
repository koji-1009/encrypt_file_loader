import 'dart:convert';

/// One parameter of a `Content-Disposition` header: its name, then either a
/// quoted string or a token as its value.
final _parameter = RegExp(
  r''';\s*([^\s;=]+)\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^\s;]*))''',
);

/// An escaped character in a quoted string.
final _quotedPair = RegExp(r'\\(.)');

/// An RFC 8187 `ext-value`: a charset, a language and the encoded value.
final _extendedValue = RegExp(r"^([^']*)'[^']*'(.*)$");

final _hexByte = RegExp(r'^[0-9A-Fa-f]{2}$');

final _pathSeparator = RegExp(r'[/\\]');

/// Returns the file name that the `Content-Disposition` header [value] gives,
/// or `null` if it gives none.
///
/// As RFC 6266 specifies, `filename*` takes precedence over `filename`, and
/// only the last component of a path is used, so the result contains neither
/// `/` nor `\`.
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

/// Decodes an RFC 8187 `ext-value` such as `UTF-8''%E2%82%AC%20rates`, or
/// returns `null` if [value] isn't a valid one in UTF-8 or ISO-8859-1.
String? _decodeExtendedValue(String value) {
  final match = _extendedValue.firstMatch(value);
  if (match == null) {
    return null;
  }
  final bytes = _percentDecode(match[2]!);
  if (bytes == null) {
    return null;
  }
  switch (match[1]!.toLowerCase()) {
    case 'utf-8':
      try {
        return utf8.decode(bytes);
      } on FormatException {
        return null;
      }
    case 'iso-8859-1':
      return latin1.decode(bytes);
  }
  return null;
}

/// Decodes the `%XX` escapes in [value] to bytes, or returns `null` if
/// [value] has an invalid escape or a character outside ASCII.
List<int>? _percentDecode(String value) {
  final bytes = <int>[];
  for (var i = 0; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (unit == 0x25) {
      if (i + 3 > value.length) {
        return null;
      }
      final hex = value.substring(i + 1, i + 3);
      if (!_hexByte.hasMatch(hex)) {
        return null;
      }
      bytes.add(int.parse(hex, radix: 16));
      i += 2;
    } else if (unit < 0x80) {
      bytes.add(unit);
    } else {
      return null;
    }
  }
  return bytes;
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
