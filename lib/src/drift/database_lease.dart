import 'package:drift/drift.dart' show QueryExecutor;
import 'package:encrypt_file_loader/src/drift/filename.dart';
import 'package:encrypt_file_loader/src/drift/open_connection.dart';

/// Package-managed databases that a lease still claims, by name.
final _byName = <String, _SharedDatabase>{};

/// Databases on injected executors that a lease still claims, by executor.
final _byExecutor = Map<QueryExecutor, _SharedDatabase>.identity();

/// The last close of each package-managed database, by name.
///
/// Its errors are ignored: they are reported to the caller of the close, and
/// only the order of closing and opening matters here.
final _closingByName = <String, Future<void>>{};

/// A claim on a [Database] that loaders share.
///
/// Loaders that use the same database share one [Database] object, which is
/// closed when the last lease on it is released.
final class DatabaseLease {
  /// Claims the package-managed database described by [config].
  ///
  /// Leases with the same name share one database, which [open] creates when
  /// it is first used. Tests pass their own [open].
  ///
  /// Throws an [ArgumentError] if the name is empty, and a [StateError] if the
  /// database with this name is in use with a different [config].
  factory DatabaseLease.named(
    DatabaseConfig config, {
    QueryExecutor Function(DatabaseConfig config) open = openConnection,
  }) {
    final name = config.name;
    if (name.isEmpty) {
      throw ArgumentError.value(name, 'name', 'must not be empty');
    }

    final existing = _byName[name];
    if (existing != null) {
      if (existing.config != config) {
        throw StateError(
          'The database "$name" is already used by an EncryptFileLoader '
          'created with different arguments. Create every loader for this '
          'database with the same databaseDirectory, sqlite3Wasm and '
          'driftWorker, for example by passing a top-level function as '
          'databaseDirectory.',
        );
      }
      return existing.claim();
    }

    // Waiting for the previous close keeps at most one Database per name.
    final previousClose = _closingByName[name] ?? Future<void>.value();
    final shared = _SharedDatabase(
      config: config,
      openDatabase: () async {
        await previousClose;
        return Database(open(config));
      },
      closeUnopened: () => previousClose,
      onUnused: (closing) {
        _byName.remove(name);
        _closingByName[name] = _ignoreErrors(closing);
      },
    );
    _byName[name] = shared;
    return shared.claim();
  }

  /// Claims the database on [executor], and takes ownership of [executor].
  ///
  /// Leases with the same [executor] object share one database. [executor] is
  /// closed when the last of them is released, even if it was never used.
  factory DatabaseLease.executor(QueryExecutor executor) {
    final shared = _byExecutor[executor] ??= _SharedDatabase(
      config: null,
      openDatabase: () async => Database(executor),
      closeUnopened: executor.close,
      onUnused: (_) {
        _byExecutor.remove(executor);
      },
    );
    return shared.claim();
  }

  DatabaseLease._(this._shared);

  final _SharedDatabase _shared;
  Future<void>? _released;

  /// The shared database, opened when it is first used.
  ///
  /// Fails with a [StateError] after [release] has been called.
  Future<Database> get database async {
    if (_released != null) {
      throw StateError(
        'This EncryptFileLoader has been closed. '
        'Create a new EncryptFileLoader to keep using the cache.',
      );
    }
    return _shared.database;
  }

  /// Releases this lease, and closes the database if no other lease claims it.
  ///
  /// Calling this again returns the future of the first call.
  Future<void> release() => _released ??= _shared.release();
}

/// A [Database] that the leases claiming it share.
final class _SharedDatabase {
  _SharedDatabase({
    required this.config,
    required this.openDatabase,
    required this.closeUnopened,
    required this.onUnused,
  });

  /// The settings of a package-managed database, or `null` for a database on
  /// an injected executor.
  final DatabaseConfig? config;

  /// Opens the database when it is first used.
  final Future<Database> Function() openDatabase;

  /// Closes the database when it was never used.
  final Future<void> Function() closeUnopened;

  /// Called with the close of the database when no lease claims it anymore.
  final void Function(Future<void> closing) onUnused;

  int _claims = 0;
  Future<Database>? _database;

  /// The database, opened when it is first used.
  Future<Database> get database => _database ??= openDatabase();

  /// Adds a lease on this database.
  DatabaseLease claim() {
    _claims++;
    return DatabaseLease._(this);
  }

  /// Removes a lease, and closes the database when no lease is left.
  Future<void> release() {
    _claims--;
    if (_claims > 0) {
      return Future<void>.value();
    }

    final closing = _close();
    onUnused(closing);
    return closing;
  }

  Future<void> _close() async {
    final database = _database;
    if (database == null) {
      await closeUnopened();
      return;
    }
    await (await database).close();
  }
}

/// Completes when [future] completes, whether it succeeds or fails.
Future<void> _ignoreErrors(Future<void> future) async {
  try {
    await future;
  } on Object {
    // The caller of the close gets the error; only the order matters here.
  }
}
