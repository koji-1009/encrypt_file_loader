import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

const _databaseName = 'encrypt_file_loader';

/// for Web
LazyDatabase getDatabase() => LazyDatabase(() async {
  return driftDatabase(
    name: _databaseName,
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  );
});
