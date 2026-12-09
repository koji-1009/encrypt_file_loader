import 'dart:io' show Directory, Platform;

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:encrypt_file_loader/src/drift/filename.dart'
    show setBusyTimeout;
import 'package:encrypt_file_loader/src/drift/legacy_web_cache.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// Settings of a database that the package opens itself.
typedef DatabaseConfig = ({
  String name,
  Future<Directory> Function() databaseDirectory,
  Uri sqlite3Wasm,
  Uri driftWorker,
});

/// A database that the package opens itself.
final class DatabaseLocation {
  /// Creates the location of the database identified by [key].
  const DatabaseLocation({
    required this.key,
    required this.settings,
    required this.open,
  });

  /// Identifies the database: its file on native platforms, and its name on
  /// the web.
  final String key;

  /// The settings that all loaders of the database must share, or `null` if
  /// there are none.
  final Object? settings;

  /// Opens a connection to the database.
  final QueryExecutor Function() open;
}

/// Finds the database that [config] describes on the current platform.
///
/// On native platforms, the database is the file `name.sqlite` in the
/// directory that `databaseDirectory` returns, with symbolic links resolved:
/// configs whose functions return the same directory find the same database.
///
/// On the web, the database is the one called `name`, and every loader of it
/// must use the same `sqlite3Wasm` and `driftWorker`.
Future<DatabaseLocation> locateDatabase(DatabaseConfig config) async {
  final name = config.name;
  if (kIsWeb) {
    final web = DriftWebOptions(
      sqlite3Wasm: config.sqlite3Wasm,
      driftWorker: config.driftWorker,
      // Called only when the database doesn't exist yet.
      initializeDatabase: () => restoreLegacyWebCache(name),
    );
    return DatabaseLocation(
      key: name,
      settings: (config.sqlite3Wasm, config.driftWorker),
      open: () => driftDatabase(name: name, web: web),
    );
  }

  final directory = await config.databaseDirectory();
  final path =
      '${await directory.resolveSymbolicLinks()}'
      '${Platform.pathSeparator}$name.sqlite';
  return DatabaseLocation(
    key: path,
    settings: null,
    open: () => driftDatabase(
      name: name,
      native: DriftNativeOptions(
        databasePath: () async => path,
        // Runs in drift's background isolate as soon as the connection is
        // opened, before drift reads the schema version.
        setup: (database) => database.execute(setBusyTimeout),
      ),
    ),
  );
}
