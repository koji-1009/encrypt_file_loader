import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:encrypt_file_loader/src/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _key = 'https://example.com/dir/file.bin';

HttpFileSource _respond(
  http.Response response, {
  ResponseType responseType = ResponseType.bodyBytes,
}) => HttpFileSource(
  MockClient((request) async => response),
  responseType: responseType,
);

void main() {
  final fixed = DateTime.utc(2026, 12, 10, 12);

  setUp(() {
    clock = () => fixed;
  });

  tearDown(() {
    clock = DateTime.now;
  });

  test('fetch sends a GET request for the URL of the key, and returns the '
      'body', () async {
    final requests = <http.Request>[];
    final source = HttpFileSource(
      MockClient((request) async {
        requests.add(request);
        return http.Response.bytes([1, 2, 3], 200);
      }),
    );

    final file = await source.fetch(_key);

    expect(file.bytes, [1, 2, 3]);
    expect(requests.map((request) => (request.method, request.url)), [
      ('GET', Uri.parse(_key)),
    ]);
  });

  test('the file name comes from Content-Disposition, or else from the last '
      'component of the decoded path, unless that is . or ..', () async {
    final filenames = {
      (
        _key,
        'attachment; filename="fallback.json"; '
            "filename*=UTF-8''%E6%97%A5%E6%9C%AC.json",
      ): '日本.json',
      (_key, 'inline'): 'file.bin',
      ('https://example.com/dir%2F..%2Fname.json', null): 'name.json',
      (r'https://example.com/dir%5Cname.json', null): 'name.json',
      ('https://example.com/..%2F..', null): null,
      ('https://example.com/dir%5C.', null): null,
      ('https://example.com', null): null,
      ('https://example.com/', null): null,
    };
    for (final MapEntry(key: (key, disposition), value: filename)
        in filenames.entries) {
      final source = _respond(
        http.Response('', 200, headers: {'content-disposition': ?disposition}),
      );

      expect(
        (await source.fetch(key)).filename,
        filename,
        reason: '$key $disposition',
      );
    }
  });

  test('with useCacheHeaders, the file expires as the caching headers of the '
      'response say, and otherwise it never expires', () async {
    final expiries = <Map<String, String>, DateTime?>{
      {}: null,
      {'cache-control': 'max-age=60'}: fixed.add(const Duration(minutes: 1)),
      {'cache-control': 'no-store'}: fixed,
    };
    for (final MapEntry(key: headers, value: expiresAt) in expiries.entries) {
      final response = http.Response('', 200, headers: headers);
      final source = HttpFileSource(
        MockClient((request) async => response),
        useCacheHeaders: true,
      );

      expect(
        (await source.fetch(_key)).expiresAt,
        expiresAt,
        reason: '$headers',
      );
      expect(
        (await _respond(response).fetch(_key)).expiresAt,
        isNull,
        reason: '$headers',
      );
    }
  });

  test('a status other than 200 is an HttpStatusException', () async {
    final source = _respond(http.Response('', 404));

    await expectLater(
      source.fetch(_key),
      throwsA(
        isA<HttpStatusException>()
            .having((error) => error.statusCode, 'statusCode', 404)
            .having((error) => error.url, 'url', Uri.parse(_key))
            .having(
              (error) => error.toString(),
              'toString',
              'HttpStatusException: 404 for $_key',
            ),
      ),
    );
  });

  test('a ClientException, IOException or TimeoutException of the client is '
      'a FetchConnectionException', () async {
    final exceptions = <Exception>[
      http.ClientException('failed', Uri.parse(_key)),
      const HandshakeException('handshake failed'),
      TimeoutException('timed out'),
    ];
    for (final exception in exceptions) {
      final source = HttpFileSource(
        MockClient((request) async => throw exception),
      );

      await expectLater(
        source.fetch(_key),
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

  test('a FetchConnectionException shows its cause', () {
    expect(
      const FetchConnectionException().toString(),
      'FetchConnectionException',
    );
    expect(
      const FetchConnectionException('timed out').toString(),
      'FetchConnectionException: timed out',
    );
  });

  test('other exceptions of the client are rethrown', () async {
    const exception = FormatException('format');
    final source = HttpFileSource(
      MockClient((request) async => throw exception),
    );

    await expectLater(source.fetch(_key), throwsA(same(exception)));
  });

  test('a key that is not a URL is a FormatException', () async {
    final source = _respond(http.Response('', 200));

    await expectLater(source.fetch('http://['), throwsFormatException);
  });

  test('a bodyText response with bytes from 0 to 255, written like 1 or 1.0, '
      'is the file', () async {
    for (final body in ['[0, 1, 255]', '[0.0, 1e0, 2.55e2]']) {
      final source = _respond(
        http.Response(body, 200),
        responseType: ResponseType.bodyText,
      );

      expect((await source.fetch(_key)).bytes, [0, 1, 255], reason: body);
    }
  });

  test('a bodyText response that is not an array of bytes is a '
      'FormatException', () async {
    final bodies = {
      for (final text in [
        'not json',
        '{"bytes": [1, 2]}',
        '["1"]',
        '[1.5]',
        '[256]',
        '[-1]',
        '[1, null]',
      ])
        text: utf8.encode(text),
      'not UTF-8': Uint8List.fromList([0x5B, 0xFF, 0x5D]),
    };
    for (final MapEntry(key: name, value: body) in bodies.entries) {
      final source = _respond(
        http.Response.bytes(body, 200),
        responseType: ResponseType.bodyText,
      );

      await expectLater(
        source.fetch(_key),
        throwsFormatException,
        reason: name,
      );
    }
  });

  test('sources of the same client, response type and useCacheHeaders are '
      'equal', () {
    final client = MockClient((request) async => http.Response('', 200));
    final other = MockClient((request) async => http.Response('', 200));

    expect(HttpFileSource(client), HttpFileSource(client));
    expect(HttpFileSource(client).hashCode, HttpFileSource(client).hashCode);
    expect(HttpFileSource(client), isNot(HttpFileSource(other)));
    expect(
      HttpFileSource(client),
      isNot(HttpFileSource(client, responseType: ResponseType.bodyText)),
    );
    expect(
      HttpFileSource(client),
      isNot(HttpFileSource(client, useCacheHeaders: true)),
    );
  });
}
