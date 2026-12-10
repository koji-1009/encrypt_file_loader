/// @docImport 'package:encrypt_file_loader/src/http_file_fetcher.dart';
/// @docImport 'package:encrypt_file_loader/src/loader.dart';
/// @docImport 'package:encrypt_file_loader/src/result.dart';
library;

import 'dart:typed_data';

/// Sends the GET requests of an [EncryptFileLoader].
///
/// [HttpFileFetcher] sends them with a `Client` of package:http. To use
/// another HTTP client, such as package:dio, implement this interface.
abstract interface class FileFetcher {
  /// Sends a GET request for [url], and returns the response, whatever its
  /// status code.
  ///
  /// Throws a [FetchConnectionException] if no response was received, which
  /// the loader returns as a [LoaderConnectionError]. The loader returns a
  /// [FormatException] as a [LoaderFormatError], any other [Exception] as a
  /// [LoaderUrlError], and rethrows anything else.
  Future<FetchResponse> get(Uri url);
}

/// The response to a GET request of a [FileFetcher].
final class FetchResponse {
  const FetchResponse({
    required this.statusCode,
    required this.bodyBytes,
    this.contentDisposition,
  });

  final int statusCode;

  final Uint8List bodyBytes;

  /// The value of the `Content-Disposition` header, from which the loader
  /// takes the file name.
  final String? contentDisposition;
}

/// Thrown by a [FileFetcher] when no response was received, for example
/// because the server couldn't be reached.
final class FetchConnectionException implements Exception {
  const FetchConnectionException([this.cause]);

  /// The error that the HTTP client threw.
  final Object? cause;

  @override
  String toString() => cause == null
      ? 'FetchConnectionException'
      : 'FetchConnectionException: $cause';
}
