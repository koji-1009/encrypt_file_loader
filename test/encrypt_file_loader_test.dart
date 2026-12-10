import 'dart:async';
import 'dart:convert';
import 'dart:developer' show reachabilityBarrier;
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart'
    show
        ApplyInterceptor,
        QueryExecutor,
        QueryExecutorUser,
        QueryInterceptor,
        driftRuntimeOptions;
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

void main() {
  late _FixtureServer server;
  late _CloseCounter closeCounter;
  late QueryExecutor executor;
  late EncryptFileLoader loader;

  setUp(() async {
    server = await _FixtureServer.start();
    closeCounter = _CloseCounter();
    executor = NativeDatabase.memory().interceptWith(closeCounter);
    loader = EncryptFileLoader.withExecutor(executor);
  });

  tearDown(() async {
    await loader.close();
    await executor.close();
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

  test('a file name from the URL is the last component of its decoded path, '
      'unless that is . or ..', () async {
    final mocked = EncryptFileLoader.withExecutor(
      executor,
      fetcher: _FakeFetcher((url) async => _ok('')),
    );
    addTearDown(mocked.close);

    final filenames = {
      'https://example.com/dir%2F..%2Fname.json': 'name.json',
      'https://example.com/dir%5Cname.json': 'name.json',
      'https://example.com/..%2F..': null,
      'https://example.com/dir%5C.': null,
    };
    for (final MapEntry(key: url, value: filename) in filenames.entries) {
      expect(await mocked.load(url: url), LoadResult.load, reason: url);
      final result = await mocked.getData(url: url, type: const TypePlain());
      expect(result?.filename, filename, reason: url);
    }
  });

  test('concurrent loads of one URL share one download', () async {
    final requested = <Uri>[];
    final firstRequest = Completer<void>();
    final response = Completer<FetchResponse>();
    final mocked = EncryptFileLoader.withExecutor(
      executor,
      fetcher: _FakeFetcher((url) {
        requested.add(url);
        if (!firstRequest.isCompleted) {
          firstRequest.complete();
        }
        return response.future;
      }),
    );
    addTearDown(mocked.close);
    const url = 'https://example.com/data';

    final loads = Future.wait([
      mocked.load(url: url),
      mocked.loadAndDecrypt(url: url, type: const TypePlain()),
    ]);
    await firstRequest.future;
    // Lets the second load check the cache and join the download.
    await pumpEventQueue();
    response.complete(_ok('data'));

    final [load, decrypted] = await loads;
    expect(load, LoadResult.load);
    expect(
      decrypted,
      isA<LoaderSuccess>().having(
        (result) => utf8.decode(result.data),
        'text',
        'data',
      ),
    );
    expect(requested, [Uri.parse(url)]);
  });

  test('loaders with different fetchers download separately', () async {
    final release = Completer<void>();
    server.hold = release.future;
    final url = server.url('plain.json');
    final firstClient = http.Client();
    addTearDown(firstClient.close);
    final secondClient = http.Client();
    addTearDown(secondClient.close);
    final first = EncryptFileLoader.withExecutor(
      executor,
      fetcher: HttpFileFetcher(firstClient),
    );
    addTearDown(first.close);
    final second = EncryptFileLoader.withExecutor(
      executor,
      fetcher: HttpFileFetcher(secondClient),
    );
    addTearDown(second.close);

    final loads = Future.wait([first.load(url: url), second.load(url: url)]);
    await server.waitForRequests(2);
    release.complete();

    expect(await loads, [LoadResult.load, LoadResult.load]);
  });

  test('a load after a failed download downloads again', () async {
    final url = server.url('missing.json');

    expect(await loader.load(url: url), LoadResult.failed);
    expect(await loader.load(url: url), LoadResult.failed);
    expect(server.requests, ['/missing.json', '/missing.json']);
  });

  test('exceptions of the fetcher are results, and errors are '
      'rethrown', () async {
    final results = <Exception, Matcher>{
      const FetchConnectionException(): isA<LoaderConnectionError>(),
      const FormatException('format'): isA<LoaderFormatError>(),
      _TestException(): isA<LoaderUrlError>(),
    };
    for (final MapEntry(key: exception, value: result) in results.entries) {
      final failing = EncryptFileLoader.withExecutor(
        executor,
        fetcher: _FakeFetcher((url) async => throw exception),
      );

      expect(
        await failing.loadAndDecrypt(
          url: 'https://example.com/data',
          type: const TypePlain(),
        ),
        result,
        reason: '$exception',
      );
      await failing.close();
    }

    final error = StateError('from the fetcher');
    final failing = EncryptFileLoader.withExecutor(
      executor,
      fetcher: _FakeFetcher((url) async => throw error),
    );
    addTearDown(failing.close);
    await expectLater(
      failing.load(url: 'https://example.com/data'),
      throwsA(same(error)),
    );
  });

  test('downloads use the given fetcher, and the client of an HttpFileFetcher '
      'stays open', () async {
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
      executor,
      fetcher: HttpFileFetcher(client),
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

  test('without a fetcher, a loader uses one client of its own, and close '
      'closes it', () async {
    final clients = <_RecordingClient>[];
    final requested = <Uri>[];
    await http.runWithClient(
      () async {
        final own = EncryptFileLoader.withExecutor(executor);
        await own.load(url: 'https://example.com/first');
        await own.load(url: 'https://example.com/second');
        expect(clients, hasLength(1));
        expect(clients.single.closed, isFalse);
        await own.close();
      },
      () {
        final client = _RecordingClient((request) async {
          requested.add(request.url);
          return http.Response('', 200);
        });
        clients.add(client);
        return client;
      },
    );

    expect(requested, [
      Uri.parse('https://example.com/first'),
      Uri.parse('https://example.com/second'),
    ]);
    expect(clients.single.closed, isTrue);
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

  test('loadAndDecrypt decrypts AES-CTR, AES-GCM, with or without a separate '
      'authTag, and RSA-OAEP', () async {
    final plain = utf8.encode('hello world');
    final ctrKey = await AesCtrSecretKey.generateKey(128);
    final counter = List<int>.generate(16, (i) => i);
    final gcmKey = await AesGcmSecretKey.generateKey(128);
    final gcmIv = Uint8List.fromList(List<int>.generate(12, (i) => i));
    final additionalData = utf8.encode('additional data');
    final sealed = await gcmKey.encryptBytes(
      plain,
      gcmIv,
      additionalData: additionalData,
      tagLength: 96,
    );
    final tagStart = sealed.length - 12;
    final rsa = await RsaOaepPrivateKey.generateKey(
      2048,
      BigInt.from(65537),
      Hash.sha256,
    );
    final label = utf8.encode('label');

    final files = <String, (CryptoType, List<int>)>{
      'aes_ctr': (
        TypeAesCtr(key: ctrKey, counter: counter, length: 64),
        await ctrKey.encryptBytes(plain, counter, 64),
      ),
      'aes_gcm': (
        TypeAesGcm(
          key: gcmKey,
          iv: gcmIv,
          additionalData: additionalData,
          tagLength: 96,
        ),
        sealed,
      ),
      'aes_gcm_auth_tag': (
        TypeAesGcm(
          key: gcmKey,
          iv: gcmIv,
          authTag: sealed.sublist(tagStart),
          additionalData: additionalData,
          tagLength: 96,
        ),
        sealed.sublist(0, tagStart),
      ),
      'rsa_oaep': (
        TypeRsaOaep(key: rsa.privateKey, label: label),
        await rsa.publicKey.encryptBytes(plain, label: label),
      ),
    };
    final mocked = EncryptFileLoader.withExecutor(
      executor,
      fetcher: _FakeFetcher(
        (url) async => FetchResponse(
          statusCode: 200,
          bodyBytes: Uint8List.fromList(files[url.pathSegments.single]!.$2),
        ),
      ),
    );
    addTearDown(mocked.close);

    for (final MapEntry(key: name, value: (type, _)) in files.entries) {
      expect(
        await mocked.loadAndDecrypt(
          url: 'https://example.com/$name',
          type: type,
        ),
        isA<LoaderSuccess>().having(
          (result) => utf8.decode(result.data),
          'text',
          'hello world',
        ),
        reason: name,
      );
    }
  });

  test('a bodyText response that is not an array of bytes is a '
      'LoaderFormatError', () async {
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
      final mocked = EncryptFileLoader.withExecutor(
        executor,
        fetcher: _FakeFetcher(
          (url) async => FetchResponse(statusCode: 200, bodyBytes: body),
        ),
      );
      final url = 'https://example.com/${Uri.encodeComponent(name)}';

      expect(
        await mocked.loadAndDecrypt(
          url: url,
          type: const TypePlain(),
          responseType: ResponseType.bodyText,
        ),
        isA<LoaderFormatError>(),
        reason: name,
      );
      expect(
        await mocked.getData(url: url, type: const TypePlain()),
        isNull,
        reason: name,
      );
      await mocked.close();
    }
  });

  test('a bodyText response with bytes from 0 to 255, written like 1 or 1.0, '
      'is stored', () async {
    const bytes = [0, 1, 255];
    for (final body in ['[0, 1, 255]', '[0.0, 1e0, 2.55e2]']) {
      final mocked = EncryptFileLoader.withExecutor(
        executor,
        fetcher: _FakeFetcher((url) async => _ok(body)),
      );

      final result = await mocked.loadAndDecrypt(
        url: 'https://example.com/${Uri.encodeComponent(body)}',
        type: const TypePlain(),
        responseType: ResponseType.bodyText,
      );

      expect(
        result,
        isA<LoaderSuccess>().having((result) => result.data, 'data', bytes),
        reason: body,
      );
      await mocked.close();
    }
  });

  test('a file that cannot be decrypted is a LoaderDecryptError', () async {
    final url = server.url('aes_cbc.json');
    final wrongKey = await AesCbcSecretKey.importRawKey(List.filled(16, 0));
    final type = TypeAesCbc(key: wrongKey, iv: Uint8List.fromList(_aesCbcIv));

    expect(
      await loader.loadAndDecrypt(
        url: url,
        type: type,
        responseType: ResponseType.bodyText,
      ),
      isA<LoaderDecryptError>()
          .having((result) => result.error, 'error', isA<OperationError>())
          .having((result) => result.stackTrace, 'stackTrace', isNotNull),
    );
    await expectLater(
      loader.getData(url: url, type: type),
      throwsA(isA<OperationError>()),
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

  test('loaders on one executor share its database, and leave it '
      'open', () async {
    final second = EncryptFileLoader.withExecutor(executor);

    await loader.load(url: server.url('plain.json'));
    expect(await second.load(url: server.url('plain.json')), LoadResult.cached);

    await loader.close();
    expect(await second.deleteAll(), 1);

    await second.close();
    expect(closeCounter.closeCount, 0);
  });

  test('a loader that was never used leaves its executor open', () async {
    final counter = _CloseCounter();
    final unused = NativeDatabase.memory().interceptWith(counter);

    await EncryptFileLoader.withExecutor(unused).close();

    expect(counter.closeCount, 0);
    await unused.close();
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
    expect(closeCounter.closeCount, 0);
  });

  test('close waits for the calls that are running', () async {
    final requested = Completer<void>();
    final response = Completer<FetchResponse>();
    final mocked = EncryptFileLoader.withExecutor(
      executor,
      fetcher: _FakeFetcher((url) {
        requested.complete();
        return response.future;
      }),
    );
    const url = 'https://example.com/data';
    final load = mocked.load(url: url);
    await requested.future;

    var closed = false;
    final closing = mocked.close().then((_) => closed = true);
    await expectLater(mocked.load(url: url), throwsStateError);
    await pumpEventQueue();
    expect(closed, isFalse);

    response.complete(_ok('data'));
    expect(await load, LoadResult.load);
    await closing;
    expect(closed, isTrue);
  });

  test('a loader that is garbage collected without close releases its '
      'database', () async {
    final recorder = _OpenRecorder();
    final recorded = NativeDatabase.memory().interceptWith(recorder);
    addTearDown(recorded.close);

    await _useAndDrop(recorded);
    await _collectGarbage();

    final second = EncryptFileLoader.withExecutor(recorded);
    addTearDown(second.close);
    await second.deleteAll();
    expect(recorder.users, hasLength(2));
  });

  test('loaders on one executor print no drift warning', () async {
    final printed = <String>[];
    final originalPrint = driftRuntimeOptions.debugPrint;
    driftRuntimeOptions.debugPrint = printed.add;
    addTearDown(() {
      driftRuntimeOptions.debugPrint = originalPrint;
    });

    final shared = NativeDatabase.memory();
    final first = EncryptFileLoader.withExecutor(shared);
    final second = EncryptFileLoader.withExecutor(shared);
    await first.deleteAll();
    await second.deleteAll();
    await first.close();
    await second.close();
    await shared.close();

    expect(printed.where((line) => line.contains('WARNING (drift)')), isEmpty);
  });

  test('an executor without a busy timeout gets one, and an executor with one '
      'keeps it', () async {
    final plain = NativeDatabase.memory();
    addTearDown(plain.close);
    final configured = NativeDatabase.memory(
      setup: (database) => database.execute('PRAGMA busy_timeout = 1234;'),
    );
    addTearDown(configured.close);

    for (final executor in [plain, configured]) {
      final loader = EncryptFileLoader.withExecutor(executor);
      await loader.deleteAll();
      await loader.close();
    }

    expect(await _busyTimeout(plain), 5000);
    expect(await _busyTimeout(configured), 1234);
  });

  test('the name must consist of letters, digits and underscores', () async {
    for (final name in ['', 'a/b', 'a.b', 'a-b']) {
      expect(
        () => EncryptFileLoader(name: name),
        throwsArgumentError,
        reason: name,
      );
    }
    await EncryptFileLoader(name: 'Az_09').close();
  });
}

Future<Object?> _busyTimeout(QueryExecutor executor) async {
  final rows = await executor.runSelect('PRAGMA busy_timeout;', const []);
  return rows.single['timeout'];
}

/// Uses a loader on [executor], and drops it without closing it: once this
/// returns, nothing refers to the loader.
Future<void> _useAndDrop(QueryExecutor executor) async {
  await EncryptFileLoader.withExecutor(executor).deleteAll();
}

/// Collects garbage until the objects that are unreachable now have been
/// collected, and lets their finalizers run.
Future<void> _collectGarbage() async {
  final barrier = reachabilityBarrier;
  final garbage = <List<int>>[];
  while (reachabilityBarrier < barrier + 2) {
    garbage.add(List<int>.filled(1 << 16, 0));
    if (garbage.length > 32) {
      garbage.clear();
    }
    await Future<void>.delayed(Duration.zero);
  }
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _FixtureServer {
  _FixtureServer._(this._server);

  final HttpServer _server;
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

  String get origin => 'http://${_server.address.host}:${_server.port}';

  String url(String path) => '$origin/$path';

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

FetchResponse _ok(String body) =>
    FetchResponse(statusCode: 200, bodyBytes: utf8.encode(body));

class _FakeFetcher implements FileFetcher {
  _FakeFetcher(this._get);

  final Future<FetchResponse> Function(Uri url) _get;

  @override
  Future<FetchResponse> get(Uri url) => _get(url);
}

class _TestException implements Exception {}

class _RecordingClient extends MockClient {
  _RecordingClient(super.fn);

  bool closed = false;

  @override
  void close() {
    closed = true;
    super.close();
  }
}

class _CloseCounter extends QueryInterceptor {
  int closeCount = 0;

  @override
  Future<void> close(QueryExecutor inner) {
    closeCount++;
    return inner.close();
  }
}

class _OpenRecorder extends QueryInterceptor {
  final Set<QueryExecutorUser> users = {};

  @override
  Future<bool> ensureOpen(QueryExecutor executor, QueryExecutorUser user) {
    users.add(user);
    return executor.ensureOpen(user);
  }
}
