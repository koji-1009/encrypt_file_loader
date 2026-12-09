import 'dart:async';

import 'package:drift/drift.dart'
    show ApplyInterceptor, QueryExecutor, QueryInterceptor, driftRuntimeOptions;
import 'package:encrypt_file_loader/src/drift/filename.dart';
import 'package:encrypt_file_loader/src/drift/open_connection.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

/// The names that [DatabaseLease.named] accepts.
final _validName = RegExp(r'^[A-Za-z0-9_]+$');

/// Package-managed databases that leases claim, by [DatabaseLocation.key].
final _byKey = <String, SharedDatabase>{};

/// Databases on injected executors that leases claim, by executor.
final _byExecutor = Map<QueryExecutor, SharedDatabase>.identity();

/// The closes of package-managed databases that are still running, by
/// [DatabaseLocation.key].
///
/// A database opens only after the previous close of its key has completed.
/// Their errors are ignored: they are reported to the caller of the close,
/// and only the order of closing and opening matters here.
final _closingByKey = <String, Future<void>>{};

/// The number of closes of package-managed databases that are still running.
@visibleForTesting
int get runningCloseCount => _closingByKey.length;

/// A loader's claim on a database that loaders share.
///
/// The claim is made when the database is first used, so a lease that is
/// never used doesn't open anything.
final class DatabaseLease {
  /// Claims the package-managed database that [config] describes.
  ///
  /// Leases share one database if [locate] finds the same
  /// [DatabaseLocation.key] for them. Tests pass their own [locate].
  ///
  /// Throws an [ArgumentError] if the name isn't made of letters, digits and
  /// underscores.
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

  /// Claims the database on [executor].
  ///
  /// Leases with the same [executor] object share one database. [executor]
  /// stays open when the database is closed: closing it is up to the caller.
  DatabaseLease.executor(QueryExecutor executor)
    : _claim = (() async => _claimExecutor(executor));

  final Future<SharedDatabase> Function() _claim;
  Future<SharedDatabase>? _shared;
  Future<void>? _released;
  int _running = 0;
  Completer<void>? _idle;

  /// Runs [action] on the shared database, which is claimed first if needed.
  ///
  /// Fails with a [StateError] after [release] has been called.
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

  /// Makes the claim, and forgets it if it fails, so that the next run tries
  /// again.
  Future<SharedDatabase> _claimOnce() async {
    try {
      return await _claim();
    } on Object {
      _shared = null;
      rethrow;
    }
  }

  /// Releases this lease once its runs are done, and closes the database if
  /// no other lease claims it.
  ///
  /// Calling this again returns the future of the first call.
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

/// A database that leases share.
final class SharedDatabase {
  SharedDatabase._({
    required this.settings,
    required this._open,
    required this._closeUnopened,
    required this._onUnused,
  });

  /// The settings that every lease of the database must share, or `null` if
  /// there are none.
  final Object? settings;

  /// Opens the database when it is first used.
  final Future<Database> Function() _open;

  /// Closes the database when it was never used.
  final Future<void> Function() _closeUnopened;

  /// Called with the close of the database when no lease claims it anymore.
  final void Function(Future<void> closing) _onUnused;
  int _claims = 0;
  Future<Database>? _database;

  /// The operations that are running on the database, by key.
  final _running = <Object, Future<Object?>>{};

  /// The database, opened when it is first used.
  Future<Database> get database => _database ??= _open();

  /// Joins the operation with [key] that is running on the database, or else
  /// runs [start] as that operation.
  ///
  /// Loaders use this to share one download of a file instead of downloading
  /// it once for each call.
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

  /// Removes a claim, and closes the database when no claim is left.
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

/// Claims the package-managed database at [location].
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

/// Claims the database on the injected [executor].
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

/// Creates a database on [executor], without drift's warning about databases
/// of the same class.
///
/// drift warns because two databases that run queries on one executor corrupt
/// it. Leases never do that: a package-managed database gets its own executor,
/// and a new database on an injected executor is created only after every
/// lease of the previous one has been released, so none of its queries is
/// running. Databases on different executors, which drift also warns about,
/// are expected.
Database _newDatabase(QueryExecutor executor) {
  final dontWarn = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  try {
    return Database(executor);
  } finally {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = dontWarn;
  }
}

/// Leaves the executor open when the database on it is closed.
final class _LeaveOpen extends QueryInterceptor {
  @override
  Future<void> close(QueryExecutor inner) async {}
}

/// Completes when [future] completes, whether it succeeds or fails.
Future<void> _ignoreErrors(Future<void> future) async {
  try {
    await future;
  } on Object {
    // The caller of the close gets the error; only the order matters here.
  }
}
