import 'dart:async';
import 'dart:io' show Directory;

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:encrypt_file_loader/src/body.dart';
import 'package:encrypt_file_loader/src/cache_store.dart';
import 'package:encrypt_file_loader/src/clock.dart';
import 'package:encrypt_file_loader/src/crypto_type.dart';
import 'package:encrypt_file_loader/src/drift/database_lease.dart';
import 'package:encrypt_file_loader/src/drift/drift_cache_store.dart';
import 'package:encrypt_file_loader/src/http_file_source.dart';
import 'package:encrypt_file_loader/src/response_type.dart';
import 'package:encrypt_file_loader/src/result.dart';
import 'package:encrypt_file_loader/src/source.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// A decrypted file and its name.
typedef DecryptResult = ({Uint8List data, String? filename});

/// The fetches that are running, by the cache they store in: the shared drift
/// database, or the [CacheStore]. Within a cache, by key, source and response
/// type.
final _fetching =
    Expando<Map<(String, FileSource, ResponseType), Future<LoadResult>>>();

/// Fetches files from a [FileSource], caches them, and decrypts them.
///
/// Files are fetched from the `source` passed to the constructor, or else
/// with an [HttpFileSource] on a client that the loader creates. A cached
/// file is fetched again once it has expired, as [SourceFile.expiresAt] says.
///
/// A loader closes only what it creates: it leaves open an executor or a
/// store that you pass to it, and the client of a `source`.
class EncryptFileLoader._(
  CacheStore store,
  Future<void> Function()? closeStore,
  FileSource? source,
) {
  /// Creates a loader that caches files in the drift database called [name],
  /// which is opened by the first method call that needs it.
  ///
  /// On Android, iOS, macOS, Linux and Windows, the database is the file
  /// `name.sqlite` in the directory that [databaseDirectory] returns, and
  /// loaders whose arguments give the same file share one connection to it.
  /// The directory must exist, or the methods throw a `FileSystemException`.
  /// The operating system may clear the default directory,
  /// [getTemporaryDirectory], to free up space. The connection waits up to 5
  /// seconds for the locks of other connections to the file, such as those of
  /// loaders in other isolates.
  ///
  /// On the web, [name] is the name of the database in the browser's storage,
  /// opened with the SQLite WebAssembly module at [sqlite3Wasm] and the drift
  /// worker at [driftWorker], which default to `sqlite3.wasm` and
  /// `drift_worker.js` relative to the app's base URL. Loaders with the same
  /// [name] share one connection. If a loader with the same [name] is open
  /// with a different [sqlite3Wasm] or [driftWorker], the methods of this
  /// loader throw a [StateError].
  ///
  /// Throws an [ArgumentError] if [name] isn't made of letters, digits and
  /// underscores.
  EncryptFileLoader({
    String name = 'encrypt_file_loader',
    Future<Directory> Function() databaseDirectory = getTemporaryDirectory,
    Uri? sqlite3Wasm,
    Uri? driftWorker,
    FileSource? source,
  }) : this._drift(
         DriftCacheStore(
           DatabaseLease.named((
             name: name,
             databaseDirectory: databaseDirectory,
             sqlite3Wasm: sqlite3Wasm ?? Uri.parse('sqlite3.wasm'),
             driftWorker: driftWorker ?? Uri.parse('drift_worker.js'),
           )),
         ),
         source,
       );

  /// Creates a loader that caches files in a drift database on [executor],
  /// such as `NativeDatabase.memory()` from `package:drift/native.dart` in
  /// tests.
  ///
  /// Loaders created with the same [executor] object share its database.
  /// Close [executor] after the loaders that use it are closed. Don't use
  /// [executor] for another drift database: the loader creates its own table
  /// in it, and drift runs the migrations of a database only when its
  /// executor is opened.
  ///
  /// When the loader opens [executor], it sets a busy timeout of 5 seconds,
  /// unless [executor] has one already. drift reads the schema version before
  /// that, so if other connections may lock the file while [executor] opens,
  /// set the timeout when you create [executor], for example with
  /// `PRAGMA busy_timeout` in its `setup`.
  EncryptFileLoader.withExecutor(QueryExecutor executor, {FileSource? source})
    : this._drift(DriftCacheStore(DatabaseLease.executor(executor)), source);

  /// Creates a loader that caches files in [store], which it doesn't close.
  ///
  /// Loaders created with the same [store] object share downloads.
  EncryptFileLoader.withStore(CacheStore store, {FileSource? source})
    : this._(store, null, source);

  EncryptFileLoader._drift(DriftCacheStore store, FileSource? source)
    : this._(store, store.close, source);

  this : _resources = _Resources(store, closeStore, source) {
    _finalizer.attach(this, _resources, detach: _resources);
  }

  static final _finalizer = Finalizer<_Resources>(
    (resources) => resources.close().ignore(),
  );

  final _Resources _resources;

  CacheStore get _store => _resources.store;

  /// Fetches and caches the file of [key] like [load], and decrypts the
  /// cached file with [type].
  Future<LoaderResult> loadAndDecrypt({
    required String key,
    required CryptoType type,
    ResponseType responseType = ResponseType.bodyBytes,
    String group = 'no_group',
  }) => _resources.run(() async {
    final (result, cached) = await _load(
      key: key,
      responseType: responseType,
      group: group,
    );
    switch (result) {
      case LoadCached() || LoadDownloaded():
        // The file may have expired since it was loaded, as one that the
        // source makes expire at once has: it is still the file just loaded.
        final cache = cached ?? await _store.get(key);
        if (cache == null) {
          return const LoaderEmpty();
        }

        final DecryptResult decrypted;
        try {
          decrypted = await type.decrypt(
            bytes: cache.bytes,
            filename: cache.filename,
          );
        } on Object catch (error, stackTrace) {
          // webcrypto throws Errors as well as Exceptions, such as an
          // OperationError for a wrong key.
          return LoaderDecryptError(error: error, stackTrace: stackTrace);
        }
        return LoaderSuccess(
          data: decrypted.data,
          filename: decrypted.filename,
        );
      case LoadFailed(:final error, :final stackTrace):
        return LoaderFetchError(error: error, stackTrace: stackTrace);
    }
  });

  /// Fetches the file of [key] and caches it, unless it is cached already and
  /// hasn't expired.
  ///
  /// [responseType] tells how the fetched bytes hold the file. A
  /// [FormatException] from reading them is a [LoadFailed].
  ///
  /// Calls for the same [key] that run at the same time, on loaders that
  /// share a cache and fetch with equal sources, with the same
  /// [responseType], share one fetch and its result. The file is stored with
  /// the [group] of the call that started the fetch.
  Future<LoadResult> load({
    required String key,
    ResponseType responseType = ResponseType.bodyBytes,
    String group = 'no_group',
  }) => _resources.run(() async {
    final (result, _) = await _load(
      key: key,
      responseType: responseType,
      group: group,
    );
    return result;
  });

  /// Loads the file of [key] like [load], and returns the cached file too if
  /// it was cached already, so that [loadAndDecrypt] doesn't read it again.
  Future<(LoadResult, CachedFile?)> _load({
    required String key,
    required ResponseType responseType,
    required String group,
  }) async {
    final cached = await _store.get(key);
    if (cached != null && !_hasExpired(cached)) {
      return (const LoadCached(), cached);
    }

    final store = _store;
    final source = _resources.source;
    final fetching = _fetching[await _scope()] ??= {};
    final fetchKey = (key, source, responseType);
    final running = fetching[fetchKey];
    if (running != null) {
      return (await running, null);
    }

    final started = _fetch(
      store,
      source,
      key: key,
      responseType: responseType,
      group: group,
    );
    fetching[fetchKey] = started;
    started.whenComplete(() {
      if (identical(fetching[fetchKey], started)) {
        fetching.remove(fetchKey);
      }
    }).ignore();
    return (await started, null);
  }

  /// The object by which loaders that share a cache are known: the database
  /// of a drift store, which loaders share, or else the store.
  Future<Object> _scope() async => switch (_store) {
    final DriftCacheStore store => await store.scope,
    final store => store,
  };

  static Future<LoadResult> _fetch(
    CacheStore store,
    FileSource source, {
    required String key,
    required ResponseType responseType,
    required String group,
  }) async {
    final SourceFile file;
    final Uint8List bytes;
    try {
      file = await source.fetch(key);
      bytes = fileFromBody(responseType, file.bytes);
    } on Exception catch (error, stackTrace) {
      return LoadFailed(error: error, stackTrace: stackTrace);
    }

    await store.put(
      key,
      CachedFile(
        bytes: bytes,
        filename: file.filename,
        group: group,
        updated: now(),
        expiresAt: file.expiresAt,
      ),
    );
    return const LoadDownloaded();
  }

  /// Decrypts the cached file of [key] with [type], or returns `null` if the
  /// file isn't cached or has expired.
  ///
  /// Throws the error that decrypting throws, such as an `OperationError` of
  /// package:webcrypto for a wrong key. [loadAndDecrypt] returns it as a
  /// [LoaderDecryptError] instead.
  Future<DecryptResult?> getData({
    required String key,
    required CryptoType type,
  }) => _resources.run(() async {
    final cache = await _store.get(key);
    if (cache == null || _hasExpired(cache)) {
      return null;
    }

    return type.decrypt(bytes: cache.bytes, filename: cache.filename);
  });

  /// Deletes all cached files, and returns how many were deleted.
  Future<int> deleteAll() => _resources.run(_store.deleteAll);

  /// Deletes the files of [group], and returns how many were deleted.
  Future<int> deleteGroup(String group) =>
      _resources.run(() => _store.deleteGroup(group));

  /// Deletes the files cached at or before [base], and returns how many were
  /// deleted.
  ///
  /// A drift database stores the time a file was cached to the second, so it
  /// keeps the files cached in the same second as [base].
  Future<int> deleteOldFiles(DateTime base) =>
      _resources.run(() => _store.deleteOldFiles(base));

  /// Deletes the files that have expired, and returns how many were deleted.
  Future<int> deleteExpired() =>
      _resources.run(() => _store.deleteExpired(now()));

  /// Reduces the space that the cache takes: rebuilds the file of a drift
  /// database, repacking it into a minimal amount of disk space, or calls
  /// [CacheStore.compact].
  Future<void> vacuum() => _resources.run(_store.compact);

  /// Closes this loader once its running method calls are done, together with
  /// the drift database, if the loader created it and no other loader shares
  /// it, and the client that the loader created.
  ///
  /// After this, the other methods of this loader throw a [StateError], and
  /// [close] returns the future of the first call.
  ///
  /// A loader that is garbage collected without [close] is closed by a
  /// finalizer, but Dart doesn't guarantee that finalizers run.
  Future<void> close() {
    _finalizer.detach(_resources);
    return _resources.close();
  }
}

bool _hasExpired(CachedFile file) {
  final expiresAt = file.expiresAt;
  return expiresAt != null && !expiresAt.isAfter(now());
}

/// What a loader uses and closes. The finalizer holds it, so it must not refer
/// to the loader.
final class _Resources(
  final CacheStore store,
  final Future<void> Function()? _closeStore,
  final FileSource? _source,
) {
  HttpFileSource? _ownSource;
  Future<void>? _closed;
  int _running = 0;
  Completer<void>? _idle;

  FileSource get source =>
      _source ?? (_ownSource ??= HttpFileSource(http.Client()));

  Future<T> run<T>(Future<T> Function() action) async {
    if (_closed != null) {
      throw StateError(
        'This EncryptFileLoader has been closed. '
        'Create a new EncryptFileLoader to keep using the cache.',
      );
    }
    _running++;
    try {
      return await action();
    } finally {
      _running--;
      if (_running == 0) {
        _idle?.complete();
        _idle = null;
      }
    }
  }

  Future<void> close() => _closed ??= _close();

  Future<void> _close() async {
    if (_running > 0) {
      await (_idle ??= Completer<void>()).future;
    }
    try {
      await _closeStore?.call();
    } finally {
      _ownSource?.client.close();
    }
  }
}

extension on CryptoType {
  Future<DecryptResult> decrypt({
    required Uint8List bytes,
    required String? filename,
  }) async {
    final data = switch (this) {
      TypePlain() => bytes,
      TypeAesCbc(key: final key, iv: final iv) => await key.decryptBytes(
        bytes,
        iv,
      ),
      TypeAesCtr(
        key: final key,
        counter: final counter,
        length: final length,
      ) =>
        await key.decryptBytes(bytes, counter, length),
      TypeAesGcm(
        key: final key,
        iv: final iv,
        authTag: final authTag,
        additionalData: final additionalData,
        tagLength: final tagLength,
      ) =>
        await key.decryptBytes(
          _concat(bytes, authTag),
          iv,
          additionalData: additionalData,
          tagLength: tagLength,
        ),
      TypeRsaOaep(key: final key, label: final label) => await key.decryptBytes(
        bytes,
        label: label,
      ),
    };

    return (data: data, filename: filename);
  }
}

/// [bytes] followed by [tail], as a [Uint8List]: `+` on a [Uint8List] and a
/// list that isn't typed data makes a growable list of ints.
Uint8List _concat(Uint8List bytes, List<int>? tail) {
  if (tail == null || tail.isEmpty) {
    return bytes;
  }
  return Uint8List(bytes.length + tail.length)
    ..setAll(0, bytes)
    ..setAll(bytes.length, tail);
}
