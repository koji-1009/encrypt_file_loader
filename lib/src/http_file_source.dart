/// @docImport 'package:encrypt_file_loader/src/loader.dart';
library;

import 'dart:async' show TimeoutException;
import 'dart:convert';
import 'dart:io' show IOException;
import 'dart:typed_data';

import 'package:encrypt_file_loader/src/cache_control.dart';
import 'package:encrypt_file_loader/src/clock.dart';
import 'package:encrypt_file_loader/src/content_disposition.dart';
import 'package:encrypt_file_loader/src/source.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;

/// How the response body holds the file.
enum ResponseType {
  /// The body is the file.
  bodyBytes,

  /// The body is a JSON array of the file's bytes, as integers from 0 to 255.
  /// Numbers such as `1.0` count as integers.
  bodyText,
}

/// A [FileSource] that sends a GET request for the URL of a key with a
/// `Client` of package:http.
///
/// [fetch] throws:
/// * a [FormatException] if the key isn't a URL, or the body isn't a JSON
///   array of bytes when [responseType] is [ResponseType.bodyText].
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
/// Sources with the same [client], [responseType] and [useCacheHeaders] are
/// equal, so loaders count them as the same source when they share downloads.
@immutable
final class HttpFileSource implements FileSource {
  /// Creates a source that sends requests with [client], which it doesn't
  /// close.
  const HttpFileSource(
    this.client, {
    this.responseType = ResponseType.bodyBytes,
    this.useCacheHeaders = false,
  });

  final http.Client client;

  final ResponseType responseType;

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
      bytes: switch (responseType) {
        ResponseType.bodyBytes => response.bodyBytes,
        ResponseType.bodyText => _bytesFromJson(response.bodyBytes),
      },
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
      other.responseType == responseType &&
      other.useCacheHeaders == useCacheHeaders;

  @override
  int get hashCode =>
      Object.hash(identityHashCode(client), responseType, useCacheHeaders);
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
