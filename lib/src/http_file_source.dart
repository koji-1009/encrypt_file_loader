/// @docImport 'package:encrypt_file_loader/src/loader.dart';
library;

import 'dart:async' show TimeoutException;
import 'dart:io' show IOException;

import 'package:encrypt_file_loader/src/cache_control.dart';
import 'package:encrypt_file_loader/src/clock.dart';
import 'package:encrypt_file_loader/src/content_disposition.dart';
import 'package:encrypt_file_loader/src/source.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;

/// A [FileSource] that sends a GET request for the URL of a key with a
/// `Client` of package:http, and returns the response body.
///
/// [fetch] throws:
/// * a [FormatException] if the key isn't a URL.
/// * a [FetchConnectionException] for a `ClientException`, which
///   package:http throws for a failure to communicate with the server, for an
///   [IOException], such as a `HandshakeException` that `IOClient` doesn't
///   wrap in a `ClientException`, and for a [TimeoutException], which a client
///   that adds timeouts may throw.
/// * an [HttpStatusException] for a status other than 200.
///
/// The file name is taken from the `Content-Disposition` header, `filename*`
/// before `filename`, or else from the last segment of the URL's path.
///
/// Sources with the same [client] and [useCacheHeaders] are equal, so loaders
/// count them as the same source when they share downloads.
@immutable
final class HttpFileSource implements FileSource {
  /// Creates a source that sends requests with [client], which it doesn't
  /// close.
  const HttpFileSource(this.client, {this.useCacheHeaders = false});

  final http.Client client;

  /// Whether a file expires as the `Cache-Control`, `Age` and `Expires`
  /// headers of its response say: at once for `no-store` or `no-cache`, after
  /// `max-age` less `Age`, or else at `Expires`.
  ///
  /// When this is `false`, the default, or the response has none of these
  /// headers, the file never expires.
  final bool useCacheHeaders;

  @override
  Future<SourceFile> fetch(String key) async {
    final url = Uri.parse(key);
    final http.Response response;
    try {
      response = await client.get(url);
    } on http.ClientException catch (error) {
      throw FetchConnectionException(error);
    } on IOException catch (error) {
      throw FetchConnectionException(error);
    } on TimeoutException catch (error) {
      throw FetchConnectionException(error);
    }
    if (response.statusCode != 200) {
      throw HttpStatusException(response.statusCode, url);
    }

    return SourceFile(
      bytes: response.bodyBytes,
      filename: _filename(response.headers['content-disposition'], url),
      expiresAt: useCacheHeaders
          ? expiresAtFromHeaders(response.headers, now())
          : null,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HttpFileSource &&
      identical(other.client, client) &&
      other.useCacheHeaders == useCacheHeaders;

  @override
  int get hashCode => Object.hash(identityHashCode(client), useCacheHeaders);
}

/// Thrown by [HttpFileSource] when no response was received, for example
/// because the server couldn't be reached. On the web, this includes a blocked
/// cross-origin request.
final class FetchConnectionException implements Exception {
  const FetchConnectionException([this.cause]);

  /// The error that the HTTP client threw.
  final Object? cause;

  @override
  String toString() => cause == null
      ? 'FetchConnectionException'
      : 'FetchConnectionException: $cause';
}

/// Thrown by [HttpFileSource] when the server responded with a status other
/// than 200.
final class HttpStatusException implements Exception {
  const HttpStatusException(this.statusCode, this.url);

  final int statusCode;

  final Uri url;

  @override
  String toString() => 'HttpStatusException: $statusCode for $url';
}

String? _filename(String? disposition, Uri url) {
  if (disposition != null) {
    final filename = filenameFromContentDisposition(disposition);
    if (filename != null) {
      return filename;
    }
  }
  // A decoded path segment can contain `/` or `\`.
  return lastPathComponent(url.pathSegments.lastOrNull);
}
