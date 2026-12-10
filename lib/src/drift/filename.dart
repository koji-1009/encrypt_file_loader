import 'package:drift/drift.dart';

part 'filename.g.dart';

const setBusyTimeout = 'PRAGMA busy_timeout = 5000;';

// drift_dev reads this table from the source. At run time, drift uses the
// generated $CachesTable, which overrides the columns and has its own
// $primaryKey, so this code never runs.
// coverage:ignore-start
class Caches extends Table {
  TextColumn get url => text()();
  TextColumn get group => text()();
  BlobColumn get bytes => blob()();
  TextColumn get filename => text().nullable()();
  DateTimeColumn get updated => dateTime()();

  @override
  Set<Column> get primaryKey => {url};
}
// coverage:ignore-end

@DriftDatabase(tables: [Caches])
class Database extends _$Database {
  Database(super.e);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await _waitForLocks();
      await migrator.createAll();
    },
    beforeOpen: (_) => _waitForLocks(),
  );

  /// Sets the busy timeout, unless the connection has one already, such as one
  /// that the app set on its own executor.
  Future<void> _waitForLocks() async {
    final current = await customSelect('PRAGMA busy_timeout;').getSingle();
    if (current.read<int>('timeout') == 0) {
      await customStatement(setBusyTimeout);
    }
  }

  Future<int> insertCache(CachesCompanion entry) =>
      into(caches).insertOnConflictUpdate(entry);

  Future<Cache?> getFile(String url) =>
      (select(caches)..where((tbl) => tbl.url.equals(url))).getSingleOrNull();

  Future<int> deleteAll() => delete(caches).go();

  Future<int> deleteGroup(String group) =>
      (delete(caches)..where((tbl) => tbl.group.equals(group))).go();

  Future<int> deleteOldFiles(DateTime base) => (delete(
    caches,
  )..where((tbl) => tbl.updated.isSmallerOrEqualValue(base))).go();
}
