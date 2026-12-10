import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryExecutorUser, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:encrypt_file_loader/src/drift/database_lease.dart';
import 'package:encrypt_file_loader/src/drift/open_connection.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Directory> _systemTemp() async => Directory.systemTemp;

var _nameCount = 0;

DatabaseConfig _uniqueConfig() => (
  name: 'lease_test_${_nameCount++}',
  databaseDirectory: _systemTemp,
  sqlite3Wasm: Uri.parse('sqlite3.wasm'),
  driftWorker: Uri.parse('drift_worker.js'),
);

Future<DatabaseLocation> Function(DatabaseConfig) _locate(
  QueryExecutor Function() open, {
  Object? settings,
}) =>
    (config) async =>
        DatabaseLocation(key: config.name, settings: settings, open: open);

final _memory = _locate(NativeDatabase.memory);

Future<void> _releaseQuietly(DatabaseLease lease) async {
  try {
    await lease.release();
  } on Object {
    // Some tests make closing fail on purpose.
  }
}

void main() {
  final leases = <DatabaseLease>[];

  DatabaseLease track(DatabaseLease lease) {
    leases.add(lease);
    return lease;
  }

  tearDown(() async {
    for (final lease in leases) {
      await _releaseQuietly(lease);
    }
    leases.clear();
  });

  test('the database opens on first use, once for all leases', () async {
    final config = _uniqueConfig();
    var located = 0;
    var opened = 0;
    final locate = _locate(() {
      opened++;
      return NativeDatabase.memory();
    });
    Future<DatabaseLocation> countingLocate(DatabaseConfig config) {
      located++;
      return locate(config);
    }

    final first = track(DatabaseLease.named(config, locate: countingLocate));
    final second = track(DatabaseLease.named(config, locate: countingLocate));
    expect(located, 0);

    final database = await first.run((shared) => shared.database);
    expect(await second.run((shared) => shared.database), same(database));
    expect(located, 2);
    expect(opened, 1);
  });

  test('a lease that is never used opens nothing', () async {
    var located = 0;
    final lease = DatabaseLease.named(
      _uniqueConfig(),
      locate: (config) {
        located++;
        return _memory(config);
      },
    );

    await lease.release();

    expect(located, 0);
  });

  test('a lease whose runs never use the database opens and closes nothing '
      'on release', () async {
    var opened = 0;
    final named = DatabaseLease.named(
      _uniqueConfig(),
      locate: _locate(() {
        opened++;
        return NativeDatabase.memory();
      }),
    );
    final counter = _UseCounter();
    final executor = NativeDatabase.memory().interceptWith(counter);
    addTearDown(executor.close);
    final onExecutor = DatabaseLease.executor(executor);

    for (final lease in [named, onExecutor]) {
      await lease.run((shared) async {});
      await lease.release();
    }

    expect(opened, 0);
    expect(counter.openCount, 0);
    expect(counter.closeCount, 0);
  });

  test('leases with different keys get different databases', () async {
    final first = track(DatabaseLease.named(_uniqueConfig(), locate: _memory));
    final second = track(DatabaseLease.named(_uniqueConfig(), locate: _memory));

    expect(
      await first.run((shared) => shared.database),
      isNot(same(await second.run((shared) => shared.database))),
    );
  });

  test('different settings for a key in use are a StateError', () async {
    final config = _uniqueConfig();
    final first = track(
      DatabaseLease.named(
        config,
        locate: _locate(NativeDatabase.memory, settings: 'a'),
      ),
    );
    await first.run((shared) => shared.database);

    final second = track(
      DatabaseLease.named(
        config,
        locate: _locate(NativeDatabase.memory, settings: 'b'),
      ),
    );
    await expectLater(
      second.run((shared) => shared.database),
      throwsStateError,
    );

    final third = track(
      DatabaseLease.named(
        config,
        locate: _locate(NativeDatabase.memory, settings: 'a'),
      ),
    );
    expect(
      await third.run((shared) => shared.database),
      same(await first.run((shared) => shared.database)),
    );
  });

  test('a claim that fails is made again on the next run', () async {
    var attempts = 0;
    final lease = track(
      DatabaseLease.named(
        _uniqueConfig(),
        locate: (config) async {
          attempts++;
          if (attempts == 1) {
            throw const FileSystemException('not yet');
          }
          return _memory(config);
        },
      ),
    );

    await expectLater(
      lease.run((shared) => shared.database),
      throwsA(isA<FileSystemException>()),
    );
    await lease.run((shared) => shared.database);
    expect(attempts, 2);
  });

  test('the name must consist of letters, digits and underscores', () {
    for (final name in ['', 'a/b', 'a.b', 'a-b', 'a b', '日本']) {
      expect(
        () => DatabaseLease.named((
          name: name,
          databaseDirectory: _systemTemp,
          sqlite3Wasm: Uri.parse('sqlite3.wasm'),
          driftWorker: Uri.parse('drift_worker.js'),
        ), locate: _memory),
        throwsArgumentError,
        reason: name,
      );
    }
    track(
      DatabaseLease.named((
        name: 'Az_09',
        databaseDirectory: _systemTemp,
        sqlite3Wasm: Uri.parse('sqlite3.wasm'),
        driftWorker: Uri.parse('drift_worker.js'),
      ), locate: _memory),
    );
  });

  test('the last release closes the database', () async {
    final counter = _CloseCounter();
    final config = _uniqueConfig();
    final locate = _locate(
      () => NativeDatabase.memory().interceptWith(counter),
    );

    final first = track(DatabaseLease.named(config, locate: locate));
    final second = track(DatabaseLease.named(config, locate: locate));
    await first.run((shared) async => (await shared.database).getFile('url'));
    await second.run((shared) => shared.database);

    await first.release();
    expect(counter.closeCount, 0);
    expect(
      await second.run(
        (shared) async => (await shared.database).getFile('url'),
      ),
      isNull,
    );

    await second.release();
    expect(counter.closeCount, 1);
  });

  test('release waits for the runs that have started', () async {
    final lease = track(DatabaseLease.named(_uniqueConfig(), locate: _memory));
    final gate = Completer<void>();
    final run = lease.run((shared) async {
      await gate.future;
      return (await shared.database).getFile('url');
    });

    var released = false;
    final release = lease.release().then((_) => released = true);
    await expectLater(lease.run((shared) => shared.database), throwsStateError);
    await pumpEventQueue();
    expect(released, isFalse);

    gate.complete();
    expect(await run, isNull);
    await release;
    expect(released, isTrue);
  });

  test('a new lease waits for the previous close of its key', () async {
    final config = _uniqueConfig();
    final closeGate = Completer<void>();
    final first = track(
      DatabaseLease.named(
        config,
        locate: _locate(
          () => NativeDatabase.memory().interceptWith(
            _BlockingClose(closeGate.future),
          ),
        ),
      ),
    );
    await first.run((shared) async => (await shared.database).getFile('url'));
    final closing = first.release();

    var secondOpened = false;
    final second = track(
      DatabaseLease.named(
        config,
        locate: _locate(() {
          secondOpened = true;
          return NativeDatabase.memory();
        }),
      ),
    );
    final secondDatabase = second.run((shared) => shared.database);
    await pumpEventQueue();
    expect(secondOpened, isFalse);
    expect(runningCloseCount, 1);

    closeGate.complete();
    await closing;
    await secondDatabase;
    expect(secondOpened, isTrue);
    await Future<void>.delayed(Duration.zero);
    expect(runningCloseCount, 0);
  });

  test('release is idempotent, and runs fail after it', () async {
    final lease = track(DatabaseLease.named(_uniqueConfig(), locate: _memory));

    final release = lease.release();
    expect(lease.release(), same(release));
    await release;

    await expectLater(lease.run((shared) => shared.database), throwsStateError);
  });

  test('a failed close does not block opening the key again', () async {
    final config = _uniqueConfig();
    final first = track(
      DatabaseLease.named(
        config,
        locate: _locate(
          () => NativeDatabase.memory().interceptWith(_FailingClose()),
        ),
      ),
    );
    await first.run((shared) async => (await shared.database).getFile('url'));
    await expectLater(first.release(), throwsStateError);

    final second = track(DatabaseLease.named(config, locate: _memory));
    expect(
      await second.run(
        (shared) async => (await shared.database).getFile('url'),
      ),
      isNull,
    );
  });

  test('leases on one executor share its database, and leave it '
      'open', () async {
    final counter = _CloseCounter();
    final executor = NativeDatabase.memory().interceptWith(counter);
    addTearDown(executor.close);
    final first = DatabaseLease.executor(executor);
    final second = DatabaseLease.executor(executor);

    final database = await first.run((shared) => shared.database);
    expect(await second.run((shared) => shared.database), same(database));

    await first.release();
    await second.release();
    expect(counter.closeCount, 0);

    final third = DatabaseLease.executor(executor);
    final reopened = await third.run((shared) => shared.database);
    expect(reopened, isNot(same(database)));
    expect(await reopened.getFile('url'), isNull);
    await third.release();
    expect(counter.closeCount, 0);
  });
}

class _CloseCounter extends QueryInterceptor {
  int closeCount = 0;

  @override
  Future<void> close(QueryExecutor inner) {
    closeCount++;
    return inner.close();
  }
}

class _UseCounter extends QueryInterceptor {
  int openCount = 0;
  int closeCount = 0;

  @override
  Future<bool> ensureOpen(QueryExecutor executor, QueryExecutorUser user) {
    openCount++;
    return executor.ensureOpen(user);
  }

  @override
  Future<void> close(QueryExecutor inner) {
    closeCount++;
    return inner.close();
  }
}

class _BlockingClose extends QueryInterceptor {
  _BlockingClose(this._gate);

  final Future<void> _gate;

  @override
  Future<void> close(QueryExecutor inner) async {
    await _gate;
    await inner.close();
  }
}

class _FailingClose extends QueryInterceptor {
  @override
  Future<void> close(QueryExecutor inner) async {
    await inner.close();
    throw StateError('close failed');
  }
}
