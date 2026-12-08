import 'dart:io' show Directory;

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:drift_flutter/drift_flutter.dart';

/// Settings of a database that the package opens itself.
typedef DatabaseConfig = ({
  String name,
  Future<Directory> Function() databaseDirectory,
  Uri sqlite3Wasm,
  Uri driftWorker,
});

/// Opens the database described by [config] on the current platform.
QueryExecutor openConnection(DatabaseConfig config) => driftDatabase(
  name: config.name,
  native: DriftNativeOptions(databaseDirectory: config.databaseDirectory),
  web: DriftWebOptions(
    sqlite3Wasm: config.sqlite3Wasm,
    driftWorker: config.driftWorker,
  ),
);
