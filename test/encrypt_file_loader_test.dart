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
import 'package:encrypt_file_loader/src/clock.dart';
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

const _key = 'https://example.com/data';

void main() {
  late _FixtureServer server;
  late _CloseCounter closeCounter;
  late QueryExecutor executor;
  late EncryptFileLoader loader;
  // Whole seconds, as drift stores them.
  var time = DateTime.utc(2026, 12, 10, 12);

  setUp(() async {
    time = DateTime.utc(2026, 12, 10, 12);
    clock = () => time;
    server = await _FixtureServer.start();
    closeCounter = _CloseCounter();
    executor = NativeDatabase.memory().interceptWith(closeCounter);
    loader = EncryptFileLoader.withExecutor(executor);
  });

  tearDown(() async {
    await loader.close();
    await executor.close();
    await server.close();
    clock = DateTime.now;
  });

  EncryptFileLoader withSource(
    Future<SourceFile> Function(String key) fetch, {
    CacheStore? store,
  }) {
    final source = _FakeSource(fetch);
    final created = store == null
        ? EncryptFileLoader.withExecutor(executor, source: source)
        : EncryptFileLoader.withStore(store, source: source);
    addTearDown(created.close);
    return created;
  }

  test('load fetches a file once, then uses the cache', () async {
    final url = server.url('plain.json');

    expect(await loader.load(key: url), isA<LoadDownloaded>());
    expect(await loader.load(key: url), isA<LoadCached>());
    expect(server.requests, ['/plain.json']);
  });

  test('getData returns the cached bytes and file name', () async {
    final url = server.url('plain.json');
    await loader.load(key: url);

    final result = await loader.getData(key: url, type: const TypePlain());

    expect(result?.data, File('fixture/plain.json').readAsBytesSync());
    expect(result?.filename, 'plain.json');
    expect(
      await loader.getData(
        key: server.url('unknown.json'),
        type: const TypePlain(),
      ),
      isNull,
    );
  });

  test('the file is cached with the name and expiry that the source '
      'gives', () async {
    final expiresAt = time.add(const Duration(minutes: 1));
    final mocked = withSource(
      (key) async => _file('data', filename: 'name.bin', expiresAt: expiresAt),
    );

    await mocked.load(key: _key);

    final cached = await mocked.getData(key: _key, type: const TypePlain());
    expect(cached?.data, utf8.encode('data'));
    expect(cached?.filename, 'name.bin');
    final rows = await executor.runSelect(
      'SELECT "updated", "expires_at" FROM "caches";',
      const [],
    );
    // drift stores times as Unix seconds.
    expect(rows.single, {
      'updated': time.millisecondsSinceEpoch ~/ 1000,
      'expires_at': expiresAt.millisecondsSinceEpoch ~/ 1000,
    });
  });

  test('an expired file is fetched again, and getData no longer returns '
      'it', () async {
    var fetches = 0;
    final mocked = withSource((key) async {
      fetches++;
      return _file(
        'version $fetches',
        expiresAt: time.add(const Duration(minutes: 1)),
      );
    });

    expect(await mocked.load(key: _key), isA<LoadDownloaded>());
    time = time.add(const Duration(seconds: 59));
    expect(await mocked.load(key: _key), isA<LoadCached>());
    expect(await mocked.getData(key: _key, type: const TypePlain()), isNotNull);

    time = time.add(const Duration(seconds: 1));
    expect(await mocked.getData(key: _key, type: const TypePlain()), isNull);
    expect(
      await mocked.loadAndDecrypt(key: _key, type: const TypePlain()),
      isA<LoaderSuccess>().having(
        (result) => utf8.decode(result.data),
        'text',
        'version 2',
      ),
    );
    expect(fetches, 2);
  });

  test('a file that expires at once is decrypted, and fetched again by the '
      'next load', () async {
    var fetches = 0;
    final mocked = withSource((key) async {
      fetches++;
      return _file('data', expiresAt: time);
    });

    expect(
      await mocked.loadAndDecrypt(key: _key, type: const TypePlain()),
      isA<LoaderSuccess>(),
    );
    expect(await mocked.load(key: _key), isA<LoadDownloaded>());
    expect(fetches, 2);
  });

  test('a file that never expires stays cached', () async {
    var fetches = 0;
    final mocked = withSource((key) async {
      fetches++;
      return _file('data');
    });

    await mocked.load(key: _key);
    time = time.add(const Duration(days: 365));

    expect(await mocked.load(key: _key), isA<LoadCached>());
    expect(fetches, 1);
  });

  test('a MaxAgeSource gives every file the same lifetime', () async {
    final mocked = EncryptFileLoader.withExecutor(
      executor,
      source: MaxAgeSource(
        _FakeSource((key) async => _file('data')),
        const Duration(minutes: 5),
      ),
    );
    addTearDown(mocked.close);

    await mocked.load(key: _key);
    time = time.add(const Duration(minutes: 5));

    expect(await mocked.load(key: _key), isA<LoadDownloaded>());
  });

  test('concurrent loads of one key share one fetch', () async {
    final requested = <String>[];
    final firstRequest = Completer<void>();
    final response = Completer<SourceFile>();
    final mocked = withSource((key) {
      requested.add(key);
      if (!firstRequest.isCompleted) {
        firstRequest.complete();
      }
      return response.future;
    });

    final loads = Future.wait([
      mocked.load(key: _key),
      mocked.loadAndDecrypt(key: _key, type: const TypePlain()),
    ]);
    await firstRequest.future;
    // Lets the second load check the cache and join the fetch.
    await pumpEventQueue();
    response.complete(_file('data'));

    final [load, decrypted] = await loads;
    expect(load, isA<LoadDownloaded>());
    expect(
      decrypted,
      isA<LoaderSuccess>().having(
        (result) => utf8.decode(result.data),
        'text',
        'data',
      ),
    );
    expect(requested, [_key]);
  });

  test('loaders with different sources fetch separately', () async {
    final release = Completer<void>();
    server.hold = release.future;
    final url = server.url('plain.json');
    final firstClient = http.Client();
    addTearDown(firstClient.close);
    final secondClient = http.Client();
    addTearDown(secondClient.close);
    final first = EncryptFileLoader.withExecutor(
      executor,
      source: HttpFileSource(firstClient),
    );
    addTearDown(first.close);
    final second = EncryptFileLoader.withExecutor(
      executor,
      source: HttpFileSource(secondClient),
    );
    addTearDown(second.close);

    final loads = Future.wait([first.load(key: url), second.load(key: url)]);
    await server.waitForRequests(2);
    release.complete();

    expect(await loads, [isA<LoadDownloaded>(), isA<LoadDownloaded>()]);
  });

  test('a load after a failed fetch fetches again', () async {
    final url = server.url('missing.json');

    for (var i = 0; i < 2; i++) {
      expect(
        await loader.load(key: url),
        isA<LoadFailed>()
            .having(
              (result) => result.error,
              'error',
              isA<HttpStatusException>().having(
                (error) => error.statusCode,
                'statusCode',
                404,
              ),
            )
            .having((result) => result.stackTrace, 'stackTrace', isNotNull),
      );
    }
    expect(server.requests, ['/missing.json', '/missing.json']);
  });

  test('exceptions of the source are results, and errors are '
      'rethrown', () async {
    final exception = _TestException();
    final failing = withSource((key) async => throw exception);

    expect(
      await failing.loadAndDecrypt(key: _key, type: const TypePlain()),
      isA<LoaderFetchError>()
          .having((result) => result.error, 'error', same(exception))
          .having((result) => result.stackTrace, 'stackTrace', isNotNull),
    );
    expect(
      await failing.load(key: _key),
      isA<LoadFailed>().having(
        (result) => result.error,
        'error',
        same(exception),
      ),
    );

    final error = StateError('from the source');
    final throwing = withSource((key) async => throw error);
    await expectLater(throwing.load(key: _key), throwsA(same(error)));
  });

  test('fetches use the given source, and the client of an HttpFileSource '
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
      source: HttpFileSource(client),
    );
    addTearDown(mocked.close);

    final result = await mocked.loadAndDecrypt(
      key: _key,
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
    expect(requested, [Uri.parse(_key)]);

    await mocked.close();
    expect(client.closed, isFalse);
  });

  test('without a source, a loader uses one client of its own, and close '
      'closes it', () async {
    final clients = <_RecordingClient>[];
    final requested = <Uri>[];
    await http.runWithClient(
      () async {
        final own = EncryptFileLoader.withExecutor(executor);
        await own.load(key: 'https://example.com/first');
        await own.load(key: 'https://example.com/second');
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
        key: server.url('plain.json'),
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
        key: server.url('missing.json'),
        type: const TypePlain(),
      ),
      isA<LoaderFetchError>().having(
        (result) => result.error,
        'error',
        isA<HttpStatusException>(),
      ),
    );

    final closedServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = closedServer.port;
    await closedServer.close(force: true);
    expect(
      await loader.loadAndDecrypt(
        key: 'http://127.0.0.1:$closedPort/plain.json',
        type: const TypePlain(),
      ),
      isA<LoaderFetchError>().having(
        (result) => result.error,
        'error',
        isA<FetchConnectionException>(),
      ),
    );
  });

  test('one loader reads each file as the responseType of its call '
      'says', () async {
    final key = await AesCbcSecretKey.importRawKey(_aesCbcKey);

    final result = await loader.loadAndDecrypt(
      key: server.url('aes_cbc.json'),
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
    expect(
      await loader.loadAndDecrypt(
        key: server.url('plain.json'),
        type: const TypePlain(),
      ),
      isA<LoaderSuccess>().having(
        (result) => result.data,
        'data',
        File('fixture/plain.json').readAsBytesSync(),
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
      'aes_gcm_empty_auth_tag': (
        TypeAesGcm(
          key: gcmKey,
          iv: gcmIv,
          authTag: const [],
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
    final mocked = withSource(
      (key) async => SourceFile(bytes: Uint8List.fromList(files[key]!.$2)),
    );

    for (final MapEntry(key: name, value: (type, _)) in files.entries) {
      expect(
        await mocked.loadAndDecrypt(key: name, type: type),
        isA<LoaderSuccess>().having(
          (result) => utf8.decode(result.data),
          'text',
          'hello world',
        ),
        reason: name,
      );
    }
  });

  test('bytes that are not what the responseType says are a FormatException, '
      'and are not cached', () async {
    final mocked = withSource((key) async => _file('not json'));

    expect(
      await mocked.loadAndDecrypt(
        key: _key,
        type: const TypePlain(),
        responseType: ResponseType.bodyText,
      ),
      isA<LoaderFetchError>().having(
        (result) => result.error,
        'error',
        isFormatException,
      ),
    );
    expect(
      await mocked.load(key: _key, responseType: ResponseType.bodyText),
      isA<LoadFailed>().having(
        (result) => result.error,
        'error',
        isFormatException,
      ),
    );
    expect(await mocked.getData(key: _key, type: const TypePlain()), isNull);
  });

  test('concurrent loads of one key with different response types fetch '
      'separately', () async {
    var fetches = 0;
    final response = Completer<SourceFile>();
    final mocked = withSource((key) {
      fetches++;
      return response.future;
    });

    final loads = Future.wait([
      mocked.load(key: _key),
      mocked.load(key: _key, responseType: ResponseType.bodyText),
    ]);
    await pumpEventQueue();
    response.complete(_file('[1, 2]'));

    expect(await loads, [isA<LoadDownloaded>(), isA<LoadDownloaded>()]);
    expect(fetches, 2);
  });

  test('a file that cannot be decrypted is a LoaderDecryptError', () async {
    final url = server.url('aes_cbc.json');
    final wrongKey = await AesCbcSecretKey.importRawKey(List.filled(16, 0));
    final type = TypeAesCbc(key: wrongKey, iv: Uint8List.fromList(_aesCbcIv));

    expect(
      await loader.loadAndDecrypt(
        key: url,
        type: type,
        responseType: ResponseType.bodyText,
      ),
      isA<LoaderDecryptError>()
          .having((result) => result.error, 'error', isA<OperationError>())
          .having((result) => result.stackTrace, 'stackTrace', isNotNull),
    );
    await expectLater(
      loader.getData(key: url, type: type),
      throwsA(isA<OperationError>()),
    );
  });

  test('delete methods return the number of deleted rows', () async {
    final mocked = withSource(
      (key) async => _file(
        key,
        expiresAt: key.startsWith('expiring')
            ? time.add(const Duration(minutes: 1))
            : null,
      ),
    );
    await mocked.load(key: 'a1', group: 'a');
    await mocked.load(key: 'a2', group: 'a');
    await mocked.load(key: 'b', group: 'b');

    expect(await mocked.deleteGroup('a'), 2);
    expect(await mocked.deleteAll(), 1);

    // The database stores times to the second: a file of the same second as
    // the base may have been cached after it, so it is kept.
    await mocked.load(key: 'old');
    time = time.add(const Duration(milliseconds: 1900));
    await mocked.load(key: 'new');
    expect(
      await mocked.deleteOldFiles(
        time.subtract(const Duration(milliseconds: 800)),
      ),
      1,
    );
    expect(
      await mocked.getData(key: 'new', type: const TypePlain()),
      isNotNull,
    );
    expect(await mocked.deleteOldFiles(time), 0);

    await mocked.load(key: 'expiring');
    expect(await mocked.deleteExpired(), 0);
    time = time.add(const Duration(minutes: 1));
    expect(await mocked.deleteExpired(), 1);
    expect(
      await mocked.getData(key: 'new', type: const TypePlain()),
      isNotNull,
    );

    await mocked.vacuum();
  });

  test('a loader on a store uses it, shares fetches with the loaders on it, '
      'and leaves it to its owner', () async {
    final store = _MemoryStore();
    final response = Completer<SourceFile>();
    var fetches = 0;
    final source = _FakeSource((key) {
      fetches++;
      return response.future;
    });
    final first = EncryptFileLoader.withStore(store, source: source);
    final second = EncryptFileLoader.withStore(store, source: source);
    addTearDown(second.close);

    final loads = Future.wait([
      first.load(key: _key, group: 'group'),
      second.load(key: _key),
    ]);
    await pumpEventQueue();
    response.complete(_file('data'));

    expect(await loads, [isA<LoadDownloaded>(), isA<LoadDownloaded>()]);
    expect(fetches, 1);
    expect(store.files[_key]?.group, 'group');
    expect(store.files[_key]?.updated, time);

    await first.vacuum();
    expect(store.compactCount, 1);

    await first.close();
    expect(await second.load(key: _key), isA<LoadCached>());

    // A cached file is read once to be checked and decrypted.
    store.getCount = 0;
    expect(
      await second.loadAndDecrypt(key: _key, type: const TypePlain()),
      isA<LoaderSuccess>(),
    );
    expect(store.getCount, 1);
  });

  test('a file deleted from the store before it was read is a '
      'LoaderEmpty', () async {
    final store = _MemoryStore()..dropPuts = true;
    final mocked = withSource((key) async => _file('data'), store: store);

    expect(
      await mocked.loadAndDecrypt(key: _key, type: const TypePlain()),
      isA<LoaderEmpty>(),
    );
  });

  test('a database of version 1 gets expires_at, and keeps its '
      'files', () async {
    final old = NativeDatabase.memory(
      setup: (database) {
        database
          ..execute(
            'CREATE TABLE "caches" ("url" TEXT NOT NULL, '
            '"group" TEXT NOT NULL, "bytes" BLOB NOT NULL, '
            '"filename" TEXT NULL, "updated" INTEGER NOT NULL, '
            'PRIMARY KEY ("url"));',
          )
          ..execute('INSERT INTO "caches" VALUES (?, ?, ?, ?, ?);', [
            _key,
            'no_group',
            utf8.encode('old'),
            'old.bin',
            0,
          ])
          ..execute('PRAGMA user_version = 1;');
      },
    );
    addTearDown(old.close);
    final upgraded = EncryptFileLoader.withExecutor(
      old,
      source: _FakeSource((key) async => _file('new', expiresAt: time)),
    );
    addTearDown(upgraded.close);

    final kept = await upgraded.getData(key: _key, type: const TypePlain());
    expect(kept?.data, utf8.encode('old'));
    expect(kept?.filename, 'old.bin');
    expect(await upgraded.load(key: _key), isA<LoadCached>());
    expect(await upgraded.load(key: 'other'), isA<LoadDownloaded>());
    expect(await upgraded.deleteExpired(), 1);
    final rows = await old.runSelect('PRAGMA user_version;', const []);
    expect(rows.single['user_version'], 2);
  });

  test('loaders on one executor share its database, and leave it '
      'open', () async {
    final second = EncryptFileLoader.withExecutor(executor);

    await loader.load(key: server.url('plain.json'));
    expect(await second.load(key: server.url('plain.json')), isA<LoadCached>());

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

    await expectLater(loader.load(key: url), throwsStateError);
    await expectLater(
      loader.loadAndDecrypt(key: url, type: const TypePlain()),
      throwsStateError,
    );
    await expectLater(
      loader.getData(key: url, type: const TypePlain()),
      throwsStateError,
    );
    await expectLater(loader.deleteAll(), throwsStateError);
    await expectLater(loader.deleteGroup('a'), throwsStateError);
    await expectLater(loader.deleteOldFiles(DateTime.now()), throwsStateError);
    await expectLater(loader.deleteExpired(), throwsStateError);
    await expectLater(loader.vacuum(), throwsStateError);
    expect(server.requests, isEmpty);

    await loader.close();
    expect(closeCounter.closeCount, 0);
  });

  test('close waits for the calls that are running', () async {
    final requested = Completer<void>();
    final response = Completer<SourceFile>();
    final mocked = EncryptFileLoader.withExecutor(
      executor,
      source: _FakeSource((key) {
        requested.complete();
        return response.future;
      }),
    );
    final load = mocked.load(key: _key);
    await requested.future;

    var closed = false;
    final closing = mocked.close().then((_) => closed = true);
    await expectLater(mocked.load(key: _key), throwsStateError);
    await pumpEventQueue();
    expect(closed, isFalse);

    response.complete(_file('data'));
    expect(await load, isA<LoadDownloaded>());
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

SourceFile _file(String body, {String? filename, DateTime? expiresAt}) =>
    SourceFile(
      bytes: utf8.encode(body),
      filename: filename,
      expiresAt: expiresAt,
    );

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

class _FixtureServer._(final HttpServer _server) {
  final requests = <String>[];

  /// When set, responses wait for this future.
  Future<void>? hold;

  static Future<_FixtureServer> start() async {
    final server = _FixtureServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    server._server.listen(server._handle);
    return server;
  }

  String url(String path) =>
      'http://${_server.address.host}:${_server.port}/$path';

  Future<void> waitForRequests(int count) async {
    while (requests.length < count) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> close() => _server.close(force: true);

  /// Serves the file at the path from `fixture/`.
  Future<void> _handle(HttpRequest request) async {
    requests.add(request.uri.path);
    await hold;
    final file = File('fixture${request.uri.path}');
    if (file.existsSync()) {
      request.response.add(await file.readAsBytes());
    } else {
      request.response.statusCode = HttpStatus.notFound;
    }
    await request.response.close();
  }
}

class _FakeSource(final Future<SourceFile> Function(String key) _fetch)
    implements FileSource {
  @override
  Future<SourceFile> fetch(String key) => _fetch(key);
}

class _MemoryStore implements CacheStore {
  final files = <String, CachedFile>{};
  int compactCount = 0;
  int getCount = 0;

  /// When set, [put] stores nothing, as if the file were deleted at once.
  bool dropPuts = false;

  @override
  Future<CachedFile?> get(String key) async {
    getCount++;
    return files[key];
  }

  @override
  Future<void> put(String key, CachedFile file) async {
    if (!dropPuts) {
      files[key] = file;
    }
  }

  @override
  Future<int> deleteAll() async {
    final count = files.length;
    files.clear();
    return count;
  }

  @override
  Future<int> deleteGroup(String group) async =>
      _deleteWhere((file) => file.group == group);

  @override
  Future<int> deleteOldFiles(DateTime base) async =>
      _deleteWhere((file) => !file.updated.isAfter(base));

  @override
  Future<int> deleteExpired(DateTime now) async => _deleteWhere(
    (file) => file.expiresAt != null && !file.expiresAt!.isAfter(now),
  );

  @override
  Future<void> compact() async {
    compactCount++;
  }

  int _deleteWhere(bool Function(CachedFile file) test) {
    final count = files.length;
    files.removeWhere((key, file) => test(file));
    return count - files.length;
  }
}

class _TestException implements Exception {}

class _RecordingClient(super.fn) extends MockClient {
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
  final users = <QueryExecutorUser>{};

  @override
  Future<bool> ensureOpen(QueryExecutor executor, QueryExecutorUser user) {
    users.add(user);
    return executor.ensureOpen(user);
  }
}
