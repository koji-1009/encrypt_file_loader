/// @docImport 'package:encrypt_file_loader/src/http_file_source.dart';
/// @docImport 'package:encrypt_file_loader/src/loader.dart';
/// @docImport 'package:encrypt_file_loader/src/max_age_source.dart';
/// @docImport 'package:encrypt_file_loader/src/result.dart';
library;

import 'dart:typed_data';

/// Where an [EncryptFileLoader] gets the files that it caches.
///
/// [HttpFileSource] gets them with a `Client` of package:http. To get files
/// from anywhere else, implement this interface.
///
/// Loads of the same key that run at the same time, on loaders that share a
/// cache and use equal sources, share one [fetch]. Override `==` and
/// `hashCode` if different objects of your source fetch the same files.
abstract interface class FileSource {
  /// Gets the file of [key].
  ///
  /// Throws an [Exception] if the file can't be got, which the loader returns
  /// as a [LoaderFetchError] or [LoadFailed]. The loader rethrows anything
  /// else.
  Future<SourceFile> fetch(String key);
}

/// A file that a [FileSource] got.
final class SourceFile {
  const SourceFile({required this.bytes, this.filename, this.expiresAt});

  /// The file, encrypted as the source holds it.
  final Uint8List bytes;

  final String? filename;

  /// When the cached file expires, after which the loader fetches it again,
  /// or `null` if it never expires. [MaxAgeSource] sets it for any source.
  final DateTime? expiresAt;
}
