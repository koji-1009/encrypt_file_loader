import 'dart:convert';
import 'dart:io' show Directory;

import 'package:drift/drift.dart' show QueryExecutor, Value;
import 'package:encrypt_file_loader/src/content_disposition.dart';
import 'package:encrypt_file_loader/src/crypto_type.dart';
import 'package:encrypt_file_loader/src/drift/database_lease.dart';
import 'package:encrypt_file_loader/src/drift/filename.dart';
import 'package:encrypt_file_loader/src/fetcher.dart';
import 'package:encrypt_file_loader/src/http_file_fetcher.dart';
import 'package:encrypt_file_loader/src/result.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// A decrypted file and its name.
typedef DecryptResult = ({Uint8List data, String? filename});

/// How the response body holds the file.
enum ResponseType {
  /// The body is the file.
  bodyBytes,

  /// The body is a JSON array of the file's bytes, as integers from 0 to 255.
  /// Numbers such as `1.0` count as integers.
  bodyText,
}

/// Downloads files, caches them in a drift database, and decrypts them.
///
/// Files are downloaded with the `fetcher` passed to the constructor, or else
/// with an [HttpFileFetcher] on a client that the loader creates. A loader
/// closes only what it creates: it leaves open an executor that you pass to
/// it, and the client of a `fetcher`.
class EncryptFileLoader {
  /// Creates a loader that caches files in the database called [name], which
  /// is opened by the first method call that needs it.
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
    FileFetcher? fetcher,
  }) : this._(
         DatabaseLease.named((
           name: name,
           databaseDirectory: databaseDirectory,
           sqlite3Wasm: sqlite3Wasm ?? Uri.parse('sqlite3.wasm'),
           driftWorker: driftWorker ?? Uri.parse('drift_worker.js'),
         )),
         fetcher,
       );

  /// Creates a loader that caches files in a database on [executor], such as
  /// `NativeDatabase.memory()` from `package:drift/native.dart` in tests.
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
  EncryptFileLoader.withExecutor(QueryExecutor executor, {FileFetcher? fetcher})
    : this._(DatabaseLease.executor(executor), fetcher);

  EncryptFileLoader._(DatabaseLease lease, FileFetcher? fetcher)
    : _resources = _Resources(lease, fetcher) {
    _finalizer.attach(this, _resources, detach: _resources);
  }

  static final _finalizer = Finalizer<_Resources>(
    (resources) => resources.close().ignore(),
  );

  final _Resources _resources;

  /// Downloads and caches the file at [url] like [load], and decrypts the
  /// cached file with [type].
  Future<LoaderResult> loadAndDecrypt({
    required String url,
    required CryptoType type,
    ResponseType responseType = ResponseType.bodyBytes,
    String group = 'no_group',
  }) => _resources.lease.run((shared) async {
    final result = await _load(
      shared,
      url: url,
      responseType: responseType,
      group: group,
    );
    switch (result) {
      case LoadResult.cached:
      case LoadResult.load:
        final cache = await (await shared.database).getFile(url);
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
      case LoadResult.failed:
        return const LoaderFailed();
      case LoadResult.connectionError:
        return const LoaderConnectionError();
      case LoadResult.urlError:
        return const LoaderUrlError();
      case LoadResult.formatError:
        return const LoaderFormatError();
    }
  });

  /// Downloads the file at [url] and caches it, unless it is cached already.
  ///
  /// The file name is taken from the `Content-Disposition` header of the
  /// response, or else from the last segment of the URL's path.
  ///
  /// Calls for the same [url] that run at the same time, on loaders that
  /// share a database and download with the same fetcher, share one download
  /// and its result. The file is stored with the [responseType] and [group]
  /// of the call that started the download.
  Future<LoadResult> load({
    required String url,
    ResponseType responseType = ResponseType.bodyBytes,
    String group = 'no_group',
  }) => _resources.lease.run(
    (shared) =>
        _load(shared, url: url, responseType: responseType, group: group),
  );

  Future<LoadResult> _load(
    SharedDatabase shared, {
    required String url,
    required ResponseType responseType,
    required String group,
  }) async {
    final database = await shared.database;
    if (await database.getFile(url) != null) {
      return LoadResult.cached;
    }

    final fetcher = _resources.fetcher;
    return shared.join(
      (url, fetcher),
      () => _download(
        database,
        fetcher,
        url: url,
        responseType: responseType,
        group: group,
      ),
    );
  }

  static Future<LoadResult> _download(
    Database database,
    FileFetcher fetcher, {
    required String url,
    required ResponseType responseType,
    required String group,
  }) async {
    final Uri uri;
    final FetchResponse response;
    try {
      uri = Uri.parse(url);
      response = await fetcher.get(uri);
    } on FetchConnectionException {
      return LoadResult.connectionError;
    } on FormatException {
      return LoadResult.formatError;
    } on Exception {
      return LoadResult.urlError;
    }
    if (response.statusCode != 200) {
      return LoadResult.failed;
    }

    final Uint8List bytes;
    try {
      bytes = switch (responseType) {
        ResponseType.bodyBytes => response.bodyBytes,
        ResponseType.bodyText => _bytesFromJson(response.bodyBytes),
      };
    } on FormatException {
      return LoadResult.formatError;
    }

    await database.insertCache(
      CachesCompanion.insert(
        url: url,
        group: group,
        bytes: bytes,
        filename: Value(_filename(response, uri)),
        updated: DateTime.now(),
      ),
    );
    return LoadResult.load;
  }

  /// Decrypts the cached file at [url] with [type], or returns `null` if the
  /// file isn't cached.
  ///
  /// Throws the error that decrypting throws, such as an `OperationError` of
  /// package:webcrypto for a wrong key. [loadAndDecrypt] returns it as a
  /// [LoaderDecryptError] instead.
  Future<DecryptResult?> getData({
    required String url,
    required CryptoType type,
  }) => _resources.lease.run((shared) async {
    final cache = await (await shared.database).getFile(url);
    if (cache == null) {
      return null;
    }

    return type.decrypt(bytes: cache.bytes, filename: cache.filename);
  });

  /// Deletes all cached files, and returns how many were deleted.
  Future<int> deleteAll() => _resources.lease.run(
    (shared) async => (await shared.database).deleteAll(),
  );

  /// Deletes the files of [group], and returns how many were deleted.
  Future<int> deleteGroup(String group) => _resources.lease.run(
    (shared) async => (await shared.database).deleteGroup(group),
  );

  /// Deletes the files cached at or before [base], and returns how many were
  /// deleted.
  Future<int> deleteOldFiles(DateTime base) => _resources.lease.run(
    (shared) async => (await shared.database).deleteOldFiles(base),
  );

  /// Rebuilds the database file,
  /// repacking it into a minimal amount of disk space.
  Future<void> vacuum() => _resources.lease.run(
    (shared) async => (await shared.database).customStatement('vacuum;'),
  );

  /// Closes this loader once its running method calls are done, together with
  /// the database, if no other loader shares it, and the client that the
  /// loader created.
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

/// What a loader closes. The finalizer holds it, so it must not refer to the
/// loader.
final class _Resources {
  _Resources(this.lease, this._fetcher);

  final DatabaseLease lease;
  final FileFetcher? _fetcher;
  HttpFileFetcher? _ownFetcher;
  Future<void>? _closed;

  FileFetcher get fetcher =>
      _fetcher ?? (_ownFetcher ??= HttpFileFetcher(http.Client()));

  Future<void> close() => _closed ??= _close();

  Future<void> _close() async {
    try {
      await lease.release();
    } finally {
      _ownFetcher?.client.close();
    }
  }
}

Uint8List _bytesFromJson(Uint8List body) {
  final Object? json = jsonDecode(utf8.decode(body));
  if (json is! List<Object?>) {
    throw const FormatException('Expected a JSON array of bytes');
  }

  final bytes = Uint8List(json.length);
  for (var i = 0; i < json.length; i++) {
    final value = json[i];
    // Compiled to JavaScript, jsonDecode returns 1.0 as the int 1, so numbers
    // like 1.0 are bytes on every platform.
    if (value is! num || value < 0 || value > 255 || value % 1 != 0) {
      throw FormatException('Expected a byte at index $i, but got $value');
    }
    bytes[i] = value.toInt();
  }
  return bytes;
}

String? _filename(FetchResponse response, Uri uri) {
  final disposition = response.contentDisposition;
  if (disposition != null) {
    final filename = filenameFromContentDisposition(disposition);
    if (filename != null) {
      return filename;
    }
  }
  // A decoded path segment can contain `/` or `\`.
  return lastPathComponent(uri.pathSegments.lastOrNull);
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
          bytes + (authTag ?? []),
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
