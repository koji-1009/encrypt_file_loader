/// @docImport 'package:encrypt_file_loader/src/fetcher.dart';
/// @docImport 'package:encrypt_file_loader/src/http_file_fetcher.dart';
/// @docImport 'package:encrypt_file_loader/src/loader.dart';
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

/// The server responded with a status other than 200.
@immutable
class LoaderFailed implements LoaderResult {
  const LoaderFailed();
}

/// No response was received, for example because the server could not be
/// reached: the fetcher threw a [FetchConnectionException].
///
/// [HttpFileFetcher] throws it for every `ClientException`, `IOException` and
/// `TimeoutException` of its client, which on the web include a blocked
/// cross-origin request.
@immutable
class LoaderConnectionError implements LoaderResult {
  const LoaderConnectionError();
}

/// The fetcher threw an [Exception] that is neither a
/// [FetchConnectionException] nor a [FormatException].
@immutable
class LoaderUrlError implements LoaderResult {
  const LoaderUrlError();
}

/// A `FormatException`, for example because a response read with
/// [ResponseType.bodyText] isn't a JSON array of integers from 0 to 255.
@immutable
class LoaderFormatError implements LoaderResult {
  const LoaderFormatError();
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
enum LoadResult {
  /// The file was cached already.
  cached,

  /// The file was downloaded and cached.
  load,

  /// See [LoaderFailed].
  failed,

  /// See [LoaderConnectionError].
  connectionError,

  /// See [LoaderUrlError].
  urlError,

  /// See [LoaderFormatError].
  formatError,
}
