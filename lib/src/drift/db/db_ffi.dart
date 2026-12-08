import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

const _databaseName = 'encrypt_file_loader';

/// for Android, iOS...
LazyDatabase getDatabase() => LazyDatabase(() async {
  return driftDatabase(
    name: _databaseName,
    native: const DriftNativeOptions(
      databaseDirectory: getTemporaryDirectory,
    ),
  );
});
