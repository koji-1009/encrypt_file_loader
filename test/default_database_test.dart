import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart'
    show OpeningDetails, QueryExecutor, QueryExecutorUser, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Answers `getTemporaryDirectory()` with [_temporaryPath].
class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this._temporaryPath);

  final String _temporaryPath;

  @override
  Future<String?> getTemporaryPath() async => _temporaryPath;
}

/// Opens a connection to a database that a loader has created, without
/// changing the database.
class _ExistingDatabase implements QueryExecutorUser {
  @override
  int get schemaVersion => 1;

  @override
  Future<void> beforeOpen(
    QueryExecutor executor,
    OpeningDetails details,
  ) async {}
}

/// Serves the files in `fixture/` on a local port.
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
      File('${directory.path}${Platform.pathSeparator}$name.sqlite');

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
    expect(await loader.load(url: url('plain.json')), LoadResult.load);
    await loader.close();

    expect(databaseFile(temporary, 'encrypt_file_loader').existsSync(), isTrue);

    final reopened = EncryptFileLoader();
    expect(await reopened.load(url: url('plain.json')), LoadResult.cached);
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
    final link = Link('${temporary.path}${Platform.pathSeparator}link');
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
    expect(await first.load(url: url('plain.json')), LoadResult.load);
    expect(await second.load(url: url('plain.json')), LoadResult.cached);
    expect(await linked.load(url: url('plain.json')), LoadResult.cached);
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
    expect(await first.load(url: url('plain.json')), LoadResult.load);
    expect(await second.load(url: url('plain.json')), LoadResult.load);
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
    await first.load(url: url('plain.json'));
    expect(await second.load(url: url('plain.json')), LoadResult.cached);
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

  test('a loader waits for the locks of other connections, also while it '
      'opens the database', () async {
    final directory = await temporary.createTemp('locked');
    Future<Directory> lockedDirectory() async => directory;
    final first = EncryptFileLoader(
      name: 'locked',
      databaseDirectory: lockedDirectory,
    );
    await first.deleteAll();
    await first.close();

    final other = NativeDatabase(databaseFile(directory, 'locked'));
    addTearDown(other.close);
    await other.ensureOpen(_ExistingDatabase());
    await other.runCustom('PRAGMA busy_timeout = 5000;');
    await other.runCustom('BEGIN EXCLUSIVE;');

    final second = EncryptFileLoader(
      name: 'locked',
      databaseDirectory: lockedDirectory,
    );
    addTearDown(second.close);
    final load = second.load(url: url('plain.json'));
    var settled = false;
    unawaited(
      load.then<void>(
        (_) => settled = true,
        onError: (Object _) => settled = true,
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(settled, isFalse);

    await other.runCustom('COMMIT;');
    expect(await load, LoadResult.load);
  });
}
