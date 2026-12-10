import 'dart:async';
import 'dart:io';

import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final url = Uri.parse('https://example.com/file');

  test('get sends a GET request, and returns the status, body and '
      'Content-Disposition of any response', () async {
    final requests = <http.Request>[];
    final fetcher = HttpFileFetcher(
      MockClient((request) async {
        requests.add(request);
        return http.Response.bytes(
          [1, 2, 3],
          404,
          headers: {'content-disposition': 'attachment; filename="a.bin"'},
        );
      }),
    );

    final response = await fetcher.get(url);

    expect(response.statusCode, 404);
    expect(response.bodyBytes, [1, 2, 3]);
    expect(response.contentDisposition, 'attachment; filename="a.bin"');
    expect(requests.map((request) => (request.method, request.url)), [
      ('GET', url),
    ]);
  });

  test('a ClientException, IOException or TimeoutException of the client is '
      'a FetchConnectionException', () async {
    final exceptions = <Exception>[
      http.ClientException('failed', url),
      const HandshakeException('handshake failed'),
      TimeoutException('timed out'),
    ];
    for (final exception in exceptions) {
      final fetcher = HttpFileFetcher(
        MockClient((request) async => throw exception),
      );

      await expectLater(
        fetcher.get(url),
        throwsA(
          isA<FetchConnectionException>().having(
            (error) => error.cause,
            'cause',
            same(exception),
          ),
        ),
        reason: '$exception',
      );
    }
  });

  test('other exceptions of the client are rethrown', () async {
    const exception = FormatException('format');
    final fetcher = HttpFileFetcher(
      MockClient((request) async => throw exception),
    );

    await expectLater(fetcher.get(url), throwsA(same(exception)));
  });

  test('fetchers of the same client are equal', () {
    final client = MockClient((request) async => http.Response('', 200));
    final other = MockClient((request) async => http.Response('', 200));

    expect(HttpFileFetcher(client), HttpFileFetcher(client));
    expect(HttpFileFetcher(client).hashCode, HttpFileFetcher(client).hashCode);
    expect(HttpFileFetcher(client), isNot(HttpFileFetcher(other)));
  });
}
