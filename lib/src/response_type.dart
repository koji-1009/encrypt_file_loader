/// @docImport 'package:encrypt_file_loader/src/source.dart';
library;

import 'dart:convert';
import 'dart:typed_data';

/// How the bytes that a [FileSource] fetches, such as the body of an HTTP
/// response, hold the file.
enum ResponseType {
  /// The bytes are the file.
  bodyBytes,

  /// The bytes are a JSON array of the file's bytes, as integers from 0 to
  /// 255. Numbers such as `1.0` count as integers.
  bodyText,
}

/// The file that [body] holds as [type] says.
///
/// Throws a [FormatException] if [type] is [ResponseType.bodyText] and [body]
/// isn't a JSON array of bytes.
Uint8List fileFromBody(ResponseType type, Uint8List body) => switch (type) {
  ResponseType.bodyBytes => body,
  ResponseType.bodyText => _bytesFromJson(body),
};

Uint8List _bytesFromJson(Uint8List body) {
  final Object? json = jsonDecode(utf8.decode(body));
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
