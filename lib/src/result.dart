/// @docImport 'package:encrypt_file_loader/src/loader.dart';
library;

import 'package:flutter/foundation.dart';

/// Result pattern on [EncryptFileLoader.loadAndDecrypt]
sealed class LoaderResult {}

/// Load is success
@immutable
class LoaderSuccess implements LoaderResult {
  const LoaderSuccess({required this.data, required this.filename});

  final Uint8List data;
  final String? filename;
}

/// Load is success but data is empty
@immutable
class LoaderEmpty implements LoaderResult {
  const LoaderEmpty();
}

/// Load is failed
@immutable
class LoaderFailed implements LoaderResult {
  const LoaderFailed();
}

/// Load is failed by SocketException, for example because the server could
/// not be reached.
///
/// On the web, such failures are reported as [LoaderUrlError].
@immutable
class LoaderConnectionError implements LoaderResult {
  const LoaderConnectionError();
}

/// Load is failed by a `ClientException` of package:http other than a
/// SocketException, for example because the response was not valid HTTP.
///
/// On the web, every failure to reach the server is reported this way.
@immutable
class LoaderUrlError implements LoaderResult {
  const LoaderUrlError();
}

/// Load is failed by FormatException
@immutable
class LoaderFormatError implements LoaderResult {
  const LoaderFormatError();
}

/// Result pattern on [EncryptFileLoader.load]
enum LoadResult {
  /// data is cached
  cached,

  /// data is loaded from server
  load,

  /// failed request
  failed,

  /// SocketException
  connectionError,

  /// `ClientException` of package:http other than SocketException
  urlError,

  /// FormatException
  formatError,
}
