import 'dart:async';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor, driftRuntimeOptions;
import 'package:encrypt_file_loader/src/drift/filename.dart';
import 'package:encrypt_file_loader/src/drift/open_connection.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

final _validName = RegExp(r'^[A-Za-z0-9_]+$');

final _byKey = <String, SharedDatabase>{};

final _byExecutor = Map<QueryExecutor, SharedDatabase>.identity();

/// The closes that are still running, by key: a database opens only after
/// the previous close of its key has completed.
final _closingByKey = <String, Future<void>>{};

@visibleForTesting
int get runningCloseCount => _closingByKey.length;

/// A loader's claim on a database that loaders share, made when the database
/// is first used, so that a lease that is never used opens nothing.
final class DatabaseLease {
  /// Tests pass their own [locate].
  DatabaseLease.named(
    DatabaseConfig config, {
    Future<DatabaseLocation> Function(DatabaseConfig config) locate =
        locateDatabase,
  }) : _claim = (() async => _claimLocation(await locate(config))) {
    if (!_validName.hasMatch(config.name)) {
      throw ArgumentError.value(
        config.name,
        'name',
        'must consist of letters, digits and underscores',
      );
    }
  }

  DatabaseLease.executor(QueryExecutor executor)
    : _claim = (() async => _claimExecutor(executor));

  final Future<SharedDatabase> Function() _claim;
  Future<SharedDatabase>? _shared;
  Future<void>? _released;
  int _running = 0;
  Completer<void>? _idle;

  Future<T> run<T>(Future<T> Function(SharedDatabase shared) action) async {
    if (_released != null) {
      throw StateError(
        'This EncryptFileLoader has been closed. '
        'Create a new EncryptFileLoader to keep using the cache.',
      );
    }
    _running++;
    try {
      return await action(await (_shared ??= _claimOnce()));
    } finally {
      _running--;
      if (_running == 0) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  /// Forgets a failed claim, so that the next run tries again.
  Future<SharedDatabase> _claimOnce() async {
    try {
      return await _claim();
    } on Object {
      _shared = null;
      rethrow;
    }
  }

  Future<void> release() => _released ??= _release();

  Future<void> _release() async {
    if (_running > 0) {
      await (_idle ??= Completer<void>()).future;
    }
    // With no run left, the claim has either been made or been forgotten.
    final shared = _shared;
    if (shared != null) {
      await (await shared)._removeClaim();
    }
  }
}

final class SharedDatabase {
  SharedDatabase._({
    required this.settings,
    required this._open,
    required this._closeUnopened,
    required this._onUnused,
  });

  final Object? settings;
  final Future<Database> Function() _open;
  final Future<void> Function() _closeUnopened;
  final void Function(Future<void> closing) _onUnused;
  int _claims = 0;
  Future<Database>? _database;
  final _running = <Object, Future<Object?>>{};

  Future<Database> get database => _database ??= _open();

  /// Returns the future of the running call with [key], or else runs [start]
  /// as that call, so that loaders share one download of a file.
  Future<T> join<T>(Object key, Future<T> Function() start) {
    if (_running[key] case final Future<T> running) {
      return running;
    }

    final started = start();
    _running[key] = started;
    started.whenComplete(() {
      if (identical(_running[key], started)) {
        _running.remove(key);
      }
    }).ignore();
    return started;
  }

  SharedDatabase _addClaim() {
    _claims++;
    return this;
  }

  Future<void> _removeClaim() {
    _claims--;
    if (_claims > 0) {
      return Future<void>.value();
    }

    final closing = _close();
    _onUnused(closing);
    return closing;
  }

  Future<void> _close() async {
    final database = _database;
    if (database == null) {
      await _closeUnopened();
      return;
    }
    await (await database).close();
  }
}

SharedDatabase _claimLocation(DatabaseLocation location) {
  final key = location.key;
  final existing = _byKey[key];
  if (existing != null) {
    if (existing.settings != location.settings) {
      throw StateError(
        'The database "$key" is already used by an EncryptFileLoader created '
        'with a different sqlite3Wasm or driftWorker. Create every loader for '
        'this database with the same sqlite3Wasm and driftWorker.',
      );
    }
    return existing._addClaim();
  }

  final previousClose = _closingByKey[key];
  final shared = SharedDatabase._(
    settings: location.settings,
    open: () async {
      await previousClose;
      return _newDatabase(location.open());
    },
    closeUnopened: () async {
      await previousClose;
    },
    onUnused: (closing) {
      _byKey.remove(key);
      final settled = _ignoreErrors(closing);
      _closingByKey[key] = settled;
      unawaited(
        settled.whenComplete(() {
          if (identical(_closingByKey[key], settled)) {
            _closingByKey.remove(key);
          }
        }),
      );
    },
  );
  _byKey[key] = shared;
  return shared._addClaim();
}

SharedDatabase _claimExecutor(QueryExecutor executor) {
  final shared = _byExecutor[executor] ??= SharedDatabase._(
    settings: null,
    open: () async => _newDatabase(executor.interceptWith(_LeaveOpen())),
    closeUnopened: () async {},
    onUnused: (_) {
      _byExecutor.remove(executor);
    },
  );
  return shared._addClaim();
}

/// Creates a database on [executor] without drift's warning about several
/// databases of the same class. The warning is about databases that run
/// queries on one executor, which leases never do: a package-managed database
/// gets its own executor, and a new database on an injected executor is
/// created only after every lease of the previous one has been released.
Database _newDatabase(QueryExecutor executor) {
  final dontWarn = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  try {
    return Database(executor);
  } finally {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = dontWarn;
  }
}

final class _LeaveOpen extends QueryInterceptor {
  @override
  Future<void> close(QueryExecutor inner) async {}
}

Future<void> _ignoreErrors(Future<void> future) async {
  try {
    await future;
  } on Object {
    // The caller of the close gets the error; only the order matters here.
  }
}
