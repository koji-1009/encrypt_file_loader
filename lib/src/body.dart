import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt_file_loader/src/response_type.dart';

/// The file that [body] holds as [type] says.
///
/// Throws a [FormatException] if [type] is [ResponseType.bodyText] and [body]
/// isn't a JSON array of bytes.
Uint8List fileFromBody(ResponseType type, Uint8List body) => switch (type) {
  ResponseType.bodyBytes => body,
  ResponseType.bodyText => _bytesFromJson(body),
};

Uint8List _bytesFromJson(Uint8List body) {
  final json = jsonDecode(utf8.decode(body)) as Object?;
  if (json is! List<Object?>) {
    throw const FormatException('Expected a JSON array of bytes');
  }

  final bytes = Uint8List(json.length);
  for (var i = 0; i < json.length; i++) {
    final value = json[i];
    // Compiled to JavaScript, jsonDecode returns 1.0 as the int 1, so numbers
    // like 1.0 are bytes on every platform.
    if (value is! num || value < 0 || value > 255 || value % 1 != 0) {
      throw FormatException('Expected a byte at index $i, but got $value');
    }
    bytes[i] = value.toInt();
  }
  return bytes;
}
