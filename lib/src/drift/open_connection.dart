import 'dart:io' show Directory;

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift_flutter/drift_flutter.dart';
import 'package:encrypt_file_loader/src/drift/filename.dart'
    show setBusyTimeout;
import 'package:flutter/foundation.dart' show kIsWeb;

typedef DatabaseConfig = ({
  String name,
  Future<Directory> Function() databaseDirectory,
  Uri sqlite3Wasm,
  Uri driftWorker,
});

final class DatabaseLocation {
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

  final QueryExecutor Function() open;
}

typedef Connect = QueryExecutor Function({
  required String name,
  DriftWebOptions? web,
  DriftNativeOptions? native,
});

/// Tests pass their own [isWeb] and [connect].
Future<DatabaseLocation> locateDatabase(
  DatabaseConfig config, {
  bool isWeb = kIsWeb,
  Connect connect = driftDatabase,
}) async {
  final name = config.name;
  if (isWeb) {
    final web = DriftWebOptions(
      sqlite3Wasm: config.sqlite3Wasm,
      driftWorker: config.driftWorker,
    );
    return DatabaseLocation(
      key: name,
      settings: (config.sqlite3Wasm, config.driftWorker),
      open: () => connect(name: name, web: web),
    );
  }

  final directory = await config.databaseDirectory();
  final path = Uri.directory(await directory.resolveSymbolicLinks())
      .resolve('$name.sqlite')
      .toFilePath();
  return DatabaseLocation(
    key: path,
    settings: null,
    open: () => connect(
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
