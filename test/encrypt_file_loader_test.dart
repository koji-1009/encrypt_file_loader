import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _aesCbcKey = [
  169, 153, 153, 89, 151, 174, 104, 213, //
  193, 185, 118, 112, 123, 39, 157, 141,
];

const _aesCbcIv = [
  205, 108, 3, 111, 125, 147, 153, 175, //
  228, 101, 195, 225, 18, 252, 192, 222,
];

Future<Directory> _systemTemp() async => Directory.systemTemp;

void main() {
  late _FixtureServer server;
  late _CloseCounter closeCounter;
  late EncryptFileLoader loader;

  setUp(() async {
    server = await _FixtureServer.start();
    closeCounter = _CloseCounter();
    loader = EncryptFileLoader.withExecutor(
      NativeDatabase.memory().interceptWith(closeCounter),
    );
  });

  tearDown(() async {
    await loader.close();
    await server.close();
  });

  test('load downloads a file once, then uses the cache', () async {
    final url = server.url('plain.json');

    expect(await loader.load(url: url), LoadResult.load);
    expect(await loader.load(url: url), LoadResult.cached);
    expect(server.requests, ['/plain.json']);
  });

  test('getData returns the cached bytes and file name', () async {
    final url = server.url('plain.json');
    await loader.load(url: url);

    final result = await loader.getData(url: url, type: const TypePlain());

    expect(result?.data, File('fixture/plain.json').readAsBytesSync());
    expect(result?.filename, 'plain.json');
    expect(
      await loader.getData(
        url: server.url('unknown.json'),
        type: const TypePlain(),
      ),
      isNull,
    );
  });

  test('the file name comes from Content-Disposition or the URL', () async {
    final disposition = Uri.encodeQueryComponent(
      'attachment; filename="fallback.json"; '
      "filename*=UTF-8''%E6%97%A5%E6%9C%AC.json",
    );
    final filenames = {
      server.url('plain.json?disposition=$disposition'): '日本.json',
      server.url('plain.json?disposition=inline'): 'plain.json',
      server.origin: null,
      '${server.origin}/': null,
    };

    for (final MapEntry(key: url, value: filename) in filenames.entries) {
      expect(await loader.load(url: url), LoadResult.load, reason: url);
      final result = await loader.getData(url: url, type: const TypePlain());
      expect(result?.filename, filename, reason: url);
    }
  });

  test('concurrent loads of one URL both succeed', () async {
    final release = Completer<void>();
    server.hold = release.future;
    final url = server.url('plain.json');

    final loads = Future.wait([loader.load(url: url), loader.load(url: url)]);
    await server.waitForRequests(2);
    release.complete();

    expect(await loads, [LoadResult.load, LoadResult.load]);
    final result = await loader.getData(url: url, type: const TypePlain());
    expect(result?.data, File('fixture/plain.json').readAsBytesSync());
  });

  test('a response that is not HTTP is a LoaderUrlError', () async {
    final socketServer = await ServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
    );
    addTearDown(socketServer.close);
    socketServer.listen((socket) async {
      socket.write('not an http response\r\n\r\n');
      await socket.flush();
      await socket.close();
    });

    expect(
      await loader.loadAndDecrypt(
        url: 'http://127.0.0.1:${socketServer.port}/plain.json',
        type: const TypePlain(),
      ),
      isA<LoaderUrlError>(),
    );
  });

  test('downloads use the injected client, which stays open', () async {
    final requested = <Uri>[];
    final client = _RecordingClient((request) async {
      requested.add(request.url);
      return http.Response.bytes(
        utf8.encode('{"key": "value"}'),
        200,
        headers: {'content-disposition': 'attachment; filename="mock.json"'},
      );
    });
    final mocked = EncryptFileLoader.withExecutor(
      NativeDatabase.memory(),
      client: client,
    );
    addTearDown(mocked.close);

    final result = await mocked.loadAndDecrypt(
      url: 'https://example.com/data',
      type: const TypePlain(),
    );

    expect(
      result,
      isA<LoaderSuccess>()
          .having(
            (result) => utf8.decode(result.data),
            'text',
            '{"key": "value"}',
          )
          .having((result) => result.filename, 'filename', 'mock.json'),
    );
    expect(requested, [Uri.parse('https://example.com/data')]);

    await mocked.close();
    expect(client.closed, isFalse);
  });

  test('a ClientException from the client is a LoaderUrlError', () async {
    final mocked = EncryptFileLoader.withExecutor(
      NativeDatabase.memory(),
      client: MockClient(
        (request) async => throw http.ClientException('failed', request.url),
      ),
    );
    addTearDown(mocked.close);

    expect(
      await mocked.loadAndDecrypt(
        url: 'https://example.com/data',
        type: const TypePlain(),
      ),
      isA<LoaderUrlError>(),
    );
  });

  test('loadAndDecrypt maps responses to results', () async {
    expect(
      await loader.loadAndDecrypt(
        url: server.url('plain.json'),
        type: const TypePlain(),
      ),
      isA<LoaderSuccess>().having(
        (result) => result.data,
        'data',
        File('fixture/plain.json').readAsBytesSync(),
      ),
    );
    expect(
      await loader.loadAndDecrypt(
        url: server.url('missing.json'),
        type: const TypePlain(),
      ),
      isA<LoaderFailed>(),
    );

    final closedServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = closedServer.port;
    await closedServer.close(force: true);
    expect(
      await loader.loadAndDecrypt(
        url: 'http://127.0.0.1:$closedPort/plain.json',
        type: const TypePlain(),
      ),
      isA<LoaderConnectionError>(),
    );
  });

  test('loadAndDecrypt decrypts AES-CBC', () async {
    final key = await AesCbcSecretKey.importRawKey(_aesCbcKey);

    final result = await loader.loadAndDecrypt(
      url: server.url('aes_cbc.json'),
      type: TypeAesCbc(key: key, iv: Uint8List.fromList(_aesCbcIv)),
      responseType: ResponseType.bodyText,
    );

    expect(
      result,
      isA<LoaderSuccess>().having(
        (result) => utf8.decode(result.data),
        'text',
        'hello world',
      ),
    );
  });

  test('delete methods return the number of deleted rows', () async {
    await loader.load(url: server.url('plain.json'), group: 'a');
    await loader.load(
      url: server.url('aes_cbc.json'),
      group: 'a',
      responseType: ResponseType.bodyText,
    );
    await loader.load(url: '${server.url('plain.json')}?b', group: 'b');

    expect(await loader.deleteGroup('a'), 2);
    expect(await loader.deleteAll(), 1);

    await loader.load(url: server.url('plain.json'));
    expect(
      await loader.deleteOldFiles(
        DateTime.now().add(const Duration(seconds: 1)),
      ),
      1,
    );

    await loader.vacuum();
  });

  test('loaders on one executor share it, and close it once', () async {
    final counter = _CloseCounter();
    final executor = NativeDatabase.memory().interceptWith(counter);
    final first = EncryptFileLoader.withExecutor(executor);
    final second = EncryptFileLoader.withExecutor(executor);

    await first.load(url: server.url('plain.json'));
    expect(await second.load(url: server.url('plain.json')), LoadResult.cached);

    await first.close();
    expect(counter.closeCount, 0);
    expect(await second.deleteAll(), 1);

    await second.close();
    expect(counter.closeCount, 1);
  });

  test('closing an unused loader closes its executor', () async {
    final counter = _CloseCounter();
    final unused = EncryptFileLoader.withExecutor(
      NativeDatabase.memory().interceptWith(counter),
    );

    await unused.close();

    expect(counter.closeCount, 1);
  });

  test('a closed loader throws a StateError', () async {
    final url = server.url('plain.json');
    await loader.close();

    await expectLater(loader.load(url: url), throwsStateError);
    await expectLater(
      loader.loadAndDecrypt(url: url, type: const TypePlain()),
      throwsStateError,
    );
    await expectLater(
      loader.getData(url: url, type: const TypePlain()),
      throwsStateError,
    );
    await expectLater(loader.deleteAll(), throwsStateError);
    await expectLater(loader.deleteGroup('a'), throwsStateError);
    await expectLater(loader.deleteOldFiles(DateTime.now()), throwsStateError);
    await expectLater(loader.vacuum(), throwsStateError);
    expect(server.requests, isEmpty);

    await loader.close();
    expect(closeCounter.closeCount, 1);
  });

  test('loaders on one executor print no drift warning', () async {
    final printed = <String>[];
    final originalPrint = driftRuntimeOptions.debugPrint;
    driftRuntimeOptions.debugPrint = printed.add;
    addTearDown(() {
      driftRuntimeOptions.debugPrint = originalPrint;
    });

    final executor = NativeDatabase.memory();
    final first = EncryptFileLoader.withExecutor(executor);
    final second = EncryptFileLoader.withExecutor(executor);
    await first.deleteAll();
    await second.deleteAll();
    await first.close();
    await second.close();

    expect(printed.where((line) => line.contains('WARNING (drift)')), isEmpty);
  });

  test('the default constructor checks its arguments without I/O', () async {
    final first = EncryptFileLoader(
      name: 'argument_check',
      databaseDirectory: () async => Directory.systemTemp,
    );
    expect(
      () => EncryptFileLoader(
        name: 'argument_check',
        databaseDirectory: () async => Directory.systemTemp,
      ),
      throwsStateError,
    );
    await first.close();

    final reopened = EncryptFileLoader(
      name: 'argument_check',
      databaseDirectory: () async => Directory.systemTemp,
    );
    await reopened.close();

    final shared = EncryptFileLoader(
      name: 'tear_off',
      databaseDirectory: _systemTemp,
    );
    final sharedAgain = EncryptFileLoader(
      name: 'tear_off',
      databaseDirectory: _systemTemp,
    );
    await shared.close();
    await sharedAgain.close();

    expect(() => EncryptFileLoader(name: ''), throwsArgumentError);
  });
}

/// A local HTTP server that serves the files in `fixture/`, and records the
/// paths it was asked for.
class _FixtureServer {
  _FixtureServer._(this._server);

  final HttpServer _server;

  /// The paths of the requests, in order.
  final List<String> requests = [];

  /// When set, responses wait for this future.
  Future<void>? hold;

  static Future<_FixtureServer> start() async {
    final server = _FixtureServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    server._server.listen(server._handle);
    return server;
  }

  /// The URL of this server, without a path.
  String get origin => 'http://${_server.address.host}:${_server.port}';

  /// The URL of [path] on this server.
  String url(String path) => '$origin/$path';

  /// Completes once the server has received [count] requests.
  Future<void> waitForRequests(int count) async {
    while (requests.length < count) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> close() => _server.close(force: true);

  /// Serves `fixture/plain.json` for `/`, and the file at the path otherwise.
  /// A `disposition` query parameter becomes the `Content-Disposition` header.
  Future<void> _handle(HttpRequest request) async {
    requests.add(request.uri.path);
    await hold;
    final path = request.uri.path == '/' ? '/plain.json' : request.uri.path;
    final file = File('fixture$path');
    final disposition = request.uri.queryParameters['disposition'];
    if (disposition != null) {
      request.response.headers.set('Content-Disposition', disposition);
    }
    if (file.existsSync()) {
      request.response.add(await file.readAsBytes());
    } else {
      request.response.statusCode = HttpStatus.notFound;
    }
    await request.response.close();
  }
}

/// A [MockClient] that records whether it was closed.
class _RecordingClient extends MockClient {
  _RecordingClient(super.fn);

  bool closed = false;

  @override
  void close() {
    closed = true;
    super.close();
  }
}

/// Counts how often the executor is closed.
class _CloseCounter extends QueryInterceptor {
  int closeCount = 0;

  @override
  Future<void> close(QueryExecutor inner) {
    closeCount++;
    return inner.close();
  }
}
