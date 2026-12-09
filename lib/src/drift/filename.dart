import 'package:drift/drift.dart';

part 'filename.g.dart';

/// The statement that makes a connection wait up to 5 seconds for the locks
/// that other connections hold on the same database file.
const setBusyTimeout = 'PRAGMA busy_timeout = 5000;';

/// Cache file's table
class Caches extends Table {
  /// primary key
  /// server url
  TextColumn get url => text()();

  /// grouping key
  TextColumn get group => text()();

  /// downloaded data
  BlobColumn get bytes => blob()();

  /// filename (nullable)
  TextColumn get filename => text().nullable()();

  /// last edited date and time
  DateTimeColumn get updated => dateTime()();

  @override
  Set<Column> get primaryKey => {url};
}

/// DataBase
@DriftDatabase(tables: [Caches])
class Database extends _$Database {
  /// Creates the database on [e]; closing the database closes [e].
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

  /// Makes the connection wait for the locks of other connections, unless it
  /// has a busy timeout already.
  ///
  /// A connection that the package opens gets one before drift reads its
  /// schema version, and an executor that the app passes may have its own.
  Future<void> _waitForLocks() async {
    final current = await customSelect('PRAGMA busy_timeout;').getSingle();
    if (current.read<int>('timeout') == 0) {
      await customStatement(setBusyTimeout);
    }
  }

  /// Insert cache file, or replace the cached file of the same URL.
  Future<int> insertCache(CachesCompanion entry) =>
      into(caches).insertOnConflictUpdate(entry);

  /// Get cache file.
  Future<Cache?> getFile(String url) =>
      (select(caches)..where((tbl) => tbl.url.equals(url))).getSingleOrNull();

  /// Delete cache file.
  /// Returns the amount of rows that were deleted.
  Future<int> deleteFile(String url) =>
      (delete(caches)..where((tbl) => tbl.url.equals(url))).go();

  /// Delete all files.
  /// Returns the amount of rows that were deleted .
  Future<int> deleteAll() => delete(caches).go();

  /// Delete files whose group value is [group].
  /// Returns the amount of rows that were deleted.
  Future<int> deleteGroup(String group) =>
      (delete(caches)..where((tbl) => tbl.group.equals(group))).go();

  /// Delete files older than the [base].
  /// Returns the amount of rows that were deleted.
  Future<int> deleteOldFiles(DateTime base) => (delete(
    caches,
  )..where((tbl) => tbl.updated.isSmallerOrEqualValue(base))).go();
}

/// Create entity for saving
CachesCompanion createEntity({
  required String url,
  required String group,
  required Uint8List bytes,
  required String? filename,
}) => CachesCompanion(
  url: Value(url),
  group: Value(group),
  bytes: Value(bytes),
  filename: Value(filename),
  updated: Value(DateTime.now()),
);
