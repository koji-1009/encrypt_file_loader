/// @docImport 'package:encrypt_file_loader/src/source.dart';
library;

/// How the bytes that a [FileSource] fetches, such as the body of an HTTP
/// response, hold the file.
enum ResponseType {
  /// The bytes are the file.
  bodyBytes,

  /// The bytes are a JSON array of the file's bytes, as integers from 0 to
  /// 255. Numbers such as `1.0` count as integers.
  bodyText,
}
