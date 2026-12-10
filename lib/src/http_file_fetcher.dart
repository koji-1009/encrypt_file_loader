import 'dart:async' show TimeoutException;
import 'dart:io' show IOException;

import 'package:encrypt_file_loader/src/fetcher.dart';
import 'package:flutter/foundation.dart' show immutable;
import 'package:http/http.dart' as http;

/// A [FileFetcher] that sends requests with a `Client` of package:http.
///
/// It throws a [FetchConnectionException] for a `ClientException`, which
/// package:http throws for a failure to communicate with the server, for an
/// [IOException], such as a `HandshakeException` that `IOClient` doesn't wrap
/// in a `ClientException`, and for a [TimeoutException], which a client that
/// adds timeouts may throw.
///
/// Fetchers of the same [client] are equal, so loaders count them as the same
/// fetcher when they share downloads.
@immutable
final class HttpFileFetcher implements FileFetcher {
  /// Creates a fetcher that sends requests with [client], which it doesn't
  /// close.
  const HttpFileFetcher(this.client);

  final http.Client client;

  @override
  Future<FetchResponse> get(Uri url) async {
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
    return FetchResponse(
      statusCode: response.statusCode,
      bodyBytes: response.bodyBytes,
      contentDisposition: response.headers['content-disposition'],
    );
  }

  @override
  bool operator ==(Object other) =>
      other is HttpFileFetcher && identical(other.client, client);

  @override
  int get hashCode => identityHashCode(client);
}
