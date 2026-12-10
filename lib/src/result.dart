/// @docImport 'package:encrypt_file_loader/src/http_file_source.dart';
/// @docImport 'package:encrypt_file_loader/src/loader.dart';
/// @docImport 'package:encrypt_file_loader/src/source.dart';
library;

import 'package:flutter/foundation.dart';

/// The result of [EncryptFileLoader.loadAndDecrypt].
sealed class LoaderResult {}

/// The file was loaded and decrypted.
@immutable
class const LoaderSuccess({
  required final Uint8List data,
  required final String? filename,
}) implements LoaderResult;

/// The file was loaded, but it was deleted from the cache before it was read.
@immutable
class const LoaderEmpty() implements LoaderResult;

/// The file wasn't cached or had expired, and the source couldn't fetch it: it
/// threw [error].
///
/// [HttpFileSource] throws a [FetchConnectionException], an
/// [HttpStatusException] or a [FormatException].
@immutable
class const LoaderFetchError({
  /// The exception that [FileSource.fetch] threw.
  required final Exception error,
  required final StackTrace stackTrace,
}) implements LoaderResult;

/// The file was loaded, but it couldn't be decrypted, for example because the
/// key is wrong or the file is damaged.
@immutable
class const LoaderDecryptError({
  /// The error that decrypting threw, such as an `OperationError` of
  /// package:webcrypto.
  required final Object error,
  required final StackTrace stackTrace,
}) implements LoaderResult;

/// The result of [EncryptFileLoader.load].
sealed class LoadResult {}

/// The file was cached already, and hasn't expired.
@immutable
class const LoadCached() implements LoadResult;

/// The file was fetched and cached.
@immutable
class const LoadDownloaded() implements LoadResult;

/// See [LoaderFetchError].
@immutable
class const LoadFailed({
  /// The exception that [FileSource.fetch] threw.
  required final Exception error,
  required final StackTrace stackTrace,
}) implements LoadResult;
