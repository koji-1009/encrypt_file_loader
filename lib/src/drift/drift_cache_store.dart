import 'package:drift/drift.dart' show Value;
import 'package:encrypt_file_loader/src/cache_store.dart';
import 'package:encrypt_file_loader/src/drift/database_lease.dart';
import 'package:encrypt_file_loader/src/drift/filename.dart';

/// The [CacheStore] of the loaders that cache files in a drift database.
final class DriftCacheStore implements CacheStore {
  DriftCacheStore(this._lease);

  final DatabaseLease _lease;

  /// The database that loaders share: loads of the same key on it share one
  /// download.
  Future<Object> get scope => _lease.shared;

  Future<Database> get _database async => (await _lease.shared).database;

  @override
  Future<CachedFile?> get(String key) async {
    final row = await (await _database).getFile(key);
    if (row == null) {
      return null;
    }
    return CachedFile(
      bytes: row.bytes,
      filename: row.filename,
      group: row.group,
      updated: row.updated,
      expiresAt: row.expiresAt,
    );
  }

  @override
  Future<void> put(String key, CachedFile file) async {
    await (await _database).insertCache(
      CachesCompanion.insert(
        url: key,
        group: file.group,
        bytes: file.bytes,
        filename: Value(file.filename),
        updated: file.updated,
        expiresAt: Value(file.expiresAt),
      ),
    );
  }

  @override
  Future<int> deleteAll() async => (await _database).deleteAll();

  @override
  Future<int> deleteGroup(String group) async =>
      (await _database).deleteGroup(group);

  @override
  Future<int> deleteOldFiles(DateTime base) async =>
      (await _database).deleteOldFiles(base);

  @override
  Future<int> deleteExpired(DateTime now) async =>
      (await _database).deleteExpired(now);

  @override
  Future<void> compact() async => (await _database).customStatement('vacuum;');

  /// Releases the database. The loader calls it once its calls are done.
  Future<void> close() => _lease.release();
}
