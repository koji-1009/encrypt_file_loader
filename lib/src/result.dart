/// @docImport 'package:encrypt_file_loader/src/http_file_source.dart';
/// @docImport 'package:encrypt_file_loader/src/loader.dart';
/// @docImport 'package:encrypt_file_loader/src/source.dart';
library;

import 'package:flutter/foundation.dart';

/// The result of [EncryptFileLoader.loadAndDecrypt].
sealed class LoaderResult {}

/// The file was loaded and decrypted.
@immutable
class LoaderSuccess implements LoaderResult {
  const LoaderSuccess({required this.data, required this.filename});

  final Uint8List data;
  final String? filename;
}

/// The file was loaded, but it was deleted from the cache before it was read.
@immutable
class LoaderEmpty implements LoaderResult {
  const LoaderEmpty();
}

/// The file wasn't cached or had expired, and the source couldn't fetch it: it
/// threw [error].
///
/// [HttpFileSource] throws a [FetchConnectionException], an
/// [HttpStatusException] or a [FormatException].
@immutable
class LoaderFetchError implements LoaderResult {
  const LoaderFetchError({required this.error, required this.stackTrace});

  /// The exception that [FileSource.fetch] threw.
  final Exception error;

  final StackTrace stackTrace;
}

/// The file was loaded, but it couldn't be decrypted, for example because the
/// key is wrong or the file is damaged.
@immutable
class LoaderDecryptError implements LoaderResult {
  const LoaderDecryptError({required this.error, required this.stackTrace});

  /// The error that decrypting threw, such as an `OperationError` of
  /// package:webcrypto.
  final Object error;

  final StackTrace stackTrace;
}

/// The result of [EncryptFileLoader.load].
sealed class LoadResult {}

/// The file was cached already, and hasn't expired.
@immutable
class LoadCached implements LoadResult {
  const LoadCached();
}

/// The file was fetched and cached.
@immutable
class LoadDownloaded implements LoadResult {
  const LoadDownloaded();
}

/// See [LoaderFetchError].
@immutable
class LoadFailed implements LoadResult {
  const LoadFailed({required this.error, required this.stackTrace});

  /// The exception that [FileSource.fetch] threw.
  final Exception error;

  final StackTrace stackTrace;
}
