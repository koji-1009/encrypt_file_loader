import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor;
import 'package:drift/native.dart';
import 'package:encrypt_file_loader/src/drift/database_lease.dart';
import 'package:encrypt_file_loader/src/drift/open_connection.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Directory> _systemTemp() async => Directory.systemTemp;

QueryExecutor _memory(DatabaseConfig _) => NativeDatabase.memory();

var _nameCount = 0;

/// A config with a name that no other test uses.
DatabaseConfig _uniqueConfig() => (
  name: 'lease_test_${_nameCount++}',
  databaseDirectory: _systemTemp,
  sqlite3Wasm: Uri.parse('sqlite3.wasm'),
  driftWorker: Uri.parse('drift_worker.js'),
);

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
    var opened = 0;
    QueryExecutor open(DatabaseConfig _) {
      opened++;
      return NativeDatabase.memory();
    }

    final first = track(DatabaseLease.named(config, open: open));
    final second = track(DatabaseLease.named(config, open: open));
    expect(opened, 0);

    final database = await first.database;
    expect(await second.database, same(database));
    expect(opened, 1);
  });

  test('leases with different names get different databases', () async {
    final first = track(DatabaseLease.named(_uniqueConfig(), open: _memory));
    final second = track(DatabaseLease.named(_uniqueConfig(), open: _memory));

    expect(await first.database, isNot(same(await second.database)));
  });

  test('a different config for a name in use throws a StateError', () {
    final config = _uniqueConfig();
    track(DatabaseLease.named(config, open: _memory));

    expect(
      () => DatabaseLease.named((
        name: config.name,
        databaseDirectory: () async => Directory.systemTemp,
        sqlite3Wasm: config.sqlite3Wasm,
        driftWorker: config.driftWorker,
      ), open: _memory),
      throwsStateError,
    );
  });

  test('the last release closes the database', () async {
    final counter = _CloseCounter();
    final config = _uniqueConfig();
    QueryExecutor open(DatabaseConfig _) =>
        NativeDatabase.memory().interceptWith(counter);

    final first = track(DatabaseLease.named(config, open: open));
    final second = track(DatabaseLease.named(config, open: open));
    await (await first.database).getFile('url');

    await first.release();
    expect(counter.closeCount, 0);
    expect(await (await second.database).getFile('url'), isNull);

    await second.release();
    expect(counter.closeCount, 1);
  });

  test('a new lease waits for the previous close of its name', () async {
    final config = _uniqueConfig();
    final closeGate = Completer<void>();
    final first = track(
      DatabaseLease.named(
        config,
        open: (_) => NativeDatabase.memory().interceptWith(
          _BlockingClose(closeGate.future),
        ),
      ),
    );
    await (await first.database).getFile('url');
    final closing = first.release();

    var secondOpened = false;
    final second = track(
      DatabaseLease.named(
        config,
        open: (_) {
          secondOpened = true;
          return NativeDatabase.memory();
        },
      ),
    );
    final secondDatabase = second.database;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(secondOpened, isFalse);

    closeGate.complete();
    await closing;
    await secondDatabase;
    expect(secondOpened, isTrue);
  });

  test('release is idempotent, and the database throws after it', () async {
    final lease = track(DatabaseLease.named(_uniqueConfig(), open: _memory));

    final release = lease.release();
    expect(lease.release(), same(release));
    await release;

    await expectLater(lease.database, throwsStateError);
  });

  test('a failed close does not block opening the name again', () async {
    final config = _uniqueConfig();
    final first = track(
      DatabaseLease.named(
        config,
        open: (_) => NativeDatabase.memory().interceptWith(_FailingClose()),
      ),
    );
    await (await first.database).getFile('url');
    await expectLater(first.release(), throwsStateError);

    final second = track(DatabaseLease.named(config, open: _memory));
    expect(await (await second.database).getFile('url'), isNull);
  });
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

/// Closes the executor only once [_gate] completes.
class _BlockingClose extends QueryInterceptor {
  _BlockingClose(this._gate);

  final Future<void> _gate;

  @override
  Future<void> close(QueryExecutor inner) async {
    await _gate;
    await inner.close();
  }
}

/// Closes the executor, then fails.
class _FailingClose extends QueryInterceptor {
  @override
  Future<void> close(QueryExecutor inner) async {
    await inner.close();
    throw StateError('close failed');
  }
}
