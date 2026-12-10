import 'dart:io';

import 'package:drift/drift.dart'
    show OpeningDetails, QueryExecutor, QueryExecutorUser, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart'
    show DriftNativeOptions, DriftWebOptions;
import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:encrypt_file_loader/src/drift/open_connection.dart'
    show locateDatabase;
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this._temporaryPath);

  final String _temporaryPath;

  @override
  Future<String?> getTemporaryPath() async => _temporaryPath;
}

class _NoMigration implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

Future<HttpServer> _serveFixtures() async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    request.response.add(
      await File('fixture${request.uri.path}').readAsBytes(),
    );
    await request.response.close();
  });
  return server;
}

void main() {
  late Directory temporary;
  late HttpServer server;

  String url(String path) =>
      'http://${server.address.host}:${server.port}/$path';

  File databaseFile(Directory directory, String name) =>
      File.fromUri(directory.uri.resolve('$name.sqlite'));

  setUp(() async {
    temporary = await Directory.systemTemp.createTemp('encrypt_file_loader');
    PathProviderPlatform.instance = _FakePathProvider(temporary.path);
    server = await _serveFixtures();
  });

  tearDown(() async {
    await server.close(force: true);
    await temporary.delete(recursive: true);
  });

  test('the default database is in the temporary directory, and keeps its '
      'data after closing', () async {
    final loader = EncryptFileLoader();
    expect(await loader.load(key: url('plain.json')), isA<LoadDownloaded>());
    await loader.close();

    expect(databaseFile(temporary, 'encrypt_file_loader').existsSync(), isTrue);

    final reopened = EncryptFileLoader();
    expect(await reopened.load(key: url('plain.json')), isA<LoadCached>());
    await reopened.close();
  });

  test('a custom name and directory decide the database file', () async {
    final directory = await temporary.createTemp('custom');
    Future<Directory> customDirectory() async => directory;

    final loader = EncryptFileLoader(
      name: 'custom_cache',
      databaseDirectory: customDirectory,
    );
    await loader.deleteAll();
    await loader.close();

    expect(databaseFile(directory, 'custom_cache').existsSync(), isTrue);
    expect(
      databaseFile(temporary, 'encrypt_file_loader').existsSync(),
      isFalse,
    );
  });

  test('loaders whose functions return the same directory share one '
      'database', () async {
    final directory = await temporary.createTemp('shared');
    final link = Link.fromUri(temporary.uri.resolve('link'));
    await link.create(directory.path);

    final first = EncryptFileLoader(
      name: 'shared_cache',
      databaseDirectory: () async => directory,
    );
    final second = EncryptFileLoader(
      name: 'shared_cache',
      databaseDirectory: () async => Directory(directory.path),
    );
    final linked = EncryptFileLoader(
      name: 'shared_cache',
      databaseDirectory: () async => Directory(link.path),
    );
    expect(await first.load(key: url('plain.json')), isA<LoadDownloaded>());
    expect(await second.load(key: url('plain.json')), isA<LoadCached>());
    expect(await linked.load(key: url('plain.json')), isA<LoadCached>());
    await first.close();
    await second.close();
    await linked.close();
  });

  test('loaders with the same name in different directories use different '
      'databases', () async {
    final firstDirectory = await temporary.createTemp('first');
    final secondDirectory = await temporary.createTemp('second');

    final first = EncryptFileLoader(
      name: 'cache',
      databaseDirectory: () async => firstDirectory,
    );
    final second = EncryptFileLoader(
      name: 'cache',
      databaseDirectory: () async => secondDirectory,
    );
    expect(await first.load(key: url('plain.json')), isA<LoadDownloaded>());
    expect(await second.load(key: url('plain.json')), isA<LoadDownloaded>());
    await first.close();
    await second.close();

    expect(databaseFile(firstDirectory, 'cache').existsSync(), isTrue);
    expect(databaseFile(secondDirectory, 'cache').existsSync(), isTrue);
  });

  test('loaders with the same name share one database, with no drift '
      'warning', () async {
    final printed = <String>[];
    final originalPrint = driftRuntimeOptions.debugPrint;
    driftRuntimeOptions.debugPrint = printed.add;
    addTearDown(() {
      driftRuntimeOptions.debugPrint = originalPrint;
    });

    final first = EncryptFileLoader();
    final second = EncryptFileLoader();
    await first.load(key: url('plain.json'));
    expect(await second.load(key: url('plain.json')), isA<LoadCached>());
    await first.close();
    await second.close();

    expect(printed.where((line) => line.contains('WARNING (drift)')), isEmpty);
  });

  test('loaders of different databases print no drift warning', () async {
    final printed = <String>[];
    final originalPrint = driftRuntimeOptions.debugPrint;
    driftRuntimeOptions.debugPrint = printed.add;
    addTearDown(() {
      driftRuntimeOptions.debugPrint = originalPrint;
    });

    final first = EncryptFileLoader(name: 'first');
    final second = EncryptFileLoader(name: 'second');
    await first.deleteAll();
    await second.deleteAll();
    await first.close();
    await second.close();

    expect(printed.where((line) => line.contains('WARNING (drift)')), isEmpty);
    expect(driftRuntimeOptions.dontWarnAboutMultipleDatabases, isFalse);
  });

  test('connections that the package opens get a busy timeout as soon as '
      'they open', () async {
    final directory = await temporary.createTemp('busy');
    final location = await locateDatabase((
      name: 'busy',
      databaseDirectory: () async => directory,
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ));
    final connection = location.open();
    addTearDown(connection.close);

    // With no migration, only the setup that the package passes to
    // drift_flutter, which drift runs before it reads the schema version, can
    // set the timeout.
    await connection.ensureOpen(_NoMigration());
    final rows = await connection.runSelect('PRAGMA busy_timeout;', const []);
    expect(rows.single['timeout'], 5000);
  });

  test('on the web, the database is the name in the browser storage, opened '
      'with the given sqlite3Wasm and driftWorker', () async {
    final sqlite3Wasm = Uri.parse('assets/sqlite3.wasm');
    final driftWorker = Uri.parse('assets/drift_worker.js');
    final connected =
        <({String name, DriftWebOptions? web, DriftNativeOptions? native})>[];
    final executor = NativeDatabase.memory();
    addTearDown(executor.close);

    final location = await locateDatabase(
      (
        name: 'web_cache',
        databaseDirectory: () => fail('The web has no database directory'),
        sqlite3Wasm: sqlite3Wasm,
        driftWorker: driftWorker,
      ),
      isWeb: true,
      connect: ({required name, web, native}) {
        connected.add((name: name, web: web, native: native));
        return executor;
      },
    );

    expect(location.key, 'web_cache');
    expect(location.settings, (sqlite3Wasm, driftWorker));
    expect(connected, isEmpty);

    expect(location.open(), same(executor));
    final (:name, :web, :native) = connected.single;
    expect(name, 'web_cache');
    expect(web?.sqlite3Wasm, sqlite3Wasm);
    expect(web?.driftWorker, driftWorker);
    expect(native, isNull);
  });
}
