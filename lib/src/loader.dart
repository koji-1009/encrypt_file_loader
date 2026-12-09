import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor;
import 'package:encrypt_file_loader/src/client_exception.dart';
import 'package:encrypt_file_loader/src/content_disposition.dart';
import 'package:encrypt_file_loader/src/crypto_type.dart';
import 'package:encrypt_file_loader/src/drift/database_lease.dart';
import 'package:encrypt_file_loader/src/drift/filename.dart';
import 'package:encrypt_file_loader/src/result.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// Decrypted result from db
typedef DecryptResult = ({Uint8List data, String? filename});

/// Encrypted data is retrieved in the response
enum ResponseType { bodyBytes, bodyText }

/// [EncryptFileLoader] is a class that loads, caches, and decrypts.
///
/// Downloaded files are cached in a drift database that loaders share:
/// loaders created with [EncryptFileLoader.new] share the database that their
/// arguments name, and loaders created with [EncryptFileLoader.withExecutor]
/// and the same executor share that executor's database. Call [close] when a
/// loader is no longer needed: the database is closed when the last loader
/// that shares it is closed.
///
/// After [close] has been called, the other methods of this loader throw a
/// [StateError].
///
/// A loader closes only what it creates: a `client` or an executor that you
/// pass to it stays open, and closing it is up to you.
class EncryptFileLoader {
  /// Creates a loader that caches files in the database called [name].
  ///
  /// The database is opened by the first method call that needs it, not by
  /// this constructor.
  ///
  /// On Android, iOS, macOS, Linux and Windows, the database is the file
  /// `name.sqlite` in the directory that [databaseDirectory] returns, and
  /// loaders whose arguments give the same file share one connection to it,
  /// whichever functions they pass. The default, [getTemporaryDirectory], is
  /// meant for caches of downloaded files, and the operating system may clear
  /// it to free up space.
  ///
  /// The connection waits up to 5 seconds for the locks that other
  /// connections hold on the same file, such as the connections of loaders in
  /// other isolates.
  ///
  /// On the web, [name] is the name of the database in the browser's storage,
  /// and the database is opened with the SQLite WebAssembly module at
  /// [sqlite3Wasm] and the drift worker at [driftWorker], which default to
  /// `sqlite3.wasm` and `drift_worker.js` relative to the app's base URL.
  /// Loaders with the same [name] share one connection. If a loader with the
  /// same [name] is open with a different [sqlite3Wasm] or [driftWorker], the
  /// methods of this loader throw a [StateError]. [databaseDirectory] is
  /// ignored on the web; [sqlite3Wasm] and [driftWorker] are ignored on other
  /// platforms.
  ///
  /// Throws an [ArgumentError] if [name] isn't made of letters, digits and
  /// underscores.
  ///
  /// Files are downloaded with `client`, which the loader doesn't close. If
  /// `client` is `null`, the loader creates its own client, and closes it in
  /// [close].
  EncryptFileLoader({
    String name = 'encrypt_file_loader',
    Future<Directory> Function() databaseDirectory = getTemporaryDirectory,
    Uri? sqlite3Wasm,
    Uri? driftWorker,
    http.Client? client,
  }) : this._(
         DatabaseLease.named((
           name: name,
           databaseDirectory: databaseDirectory,
           sqlite3Wasm: sqlite3Wasm ?? Uri.parse('sqlite3.wasm'),
           driftWorker: driftWorker ?? Uri.parse('drift_worker.js'),
         )),
         client,
       );

  /// Creates a loader that caches files in a database running on [executor].
  ///
  /// Use this to give the loader an in-memory database in tests, such as
  /// `NativeDatabase.memory()` from `package:drift/native.dart`, or to open
  /// the database yourself, for example with `driftDatabase` from
  /// `package:drift_flutter` and options that [EncryptFileLoader.new] doesn't
  /// offer.
  ///
  /// Loaders created with the same [executor] object share its database. The
  /// loader doesn't close [executor]: close it after the loaders that use it
  /// are closed. The loader creates its own table in [executor], so don't use
  /// [executor] for another drift database: drift runs the migrations of a
  /// database only when its executor is opened.
  ///
  /// When the loader opens [executor], it makes [executor] wait up to 5
  /// seconds for the locks of other connections to the same file, unless
  /// [executor] already has a busy timeout. drift reads the schema version
  /// before that, so if other connections may lock the file while [executor]
  /// opens, set the timeout when you create [executor], for example with
  /// `PRAGMA busy_timeout` in its `setup`.
  ///
  /// Files are downloaded with `client`, which the loader doesn't close. If
  /// `client` is `null`, the loader creates its own client, and closes it in
  /// [close].
  EncryptFileLoader.withExecutor(QueryExecutor executor, {http.Client? client})
    : this._(DatabaseLease.executor(executor), client);

  EncryptFileLoader._(DatabaseLease lease, http.Client? client)
    : _resources = _Resources(lease, client) {
    _finalizer.attach(this, _resources, detach: _resources);
  }

  /// Closes the resources of loaders that are garbage collected without
  /// [close].
  static final _finalizer = Finalizer<_Resources>(
    (resources) => resources.close().ignore(),
  );

  final _Resources _resources;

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

  /// Load file from server or internal db.
  ///
  /// The file name is taken from the `Content-Disposition` header of the
  /// response, or else from the last segment of the URL's path.
  ///
  /// Calls for the same [url] that run at the same time, on loaders that
  /// share a database and download with the same client, share one download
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

    final client = _resources.client;
    return shared.join(
      (url, client),
      () => _download(
        database,
        client,
        url: url,
        responseType: responseType,
        group: group,
      ),
    );
  }

  /// Downloads the file at [url] with [client], and stores it in [database].
  static Future<LoadResult> _download(
    Database database,
    http.Client client, {
    required String url,
    required ResponseType responseType,
    required String group,
  }) async {
    try {
      final uri = Uri.parse(url);
      final response = await client.get(uri);
      if (response.statusCode != 200) {
        return LoadResult.failed;
      }

      final entry = createEntity(
        url: url,
        group: group,
        bytes: switch (responseType) {
          ResponseType.bodyBytes => response.bodyBytes,
          ResponseType.bodyText => _bytesFromJson(response.body),
        },
        filename: _filename(response, uri),
      );
      await database.insertCache(entry);
      return LoadResult.load;
    } on SocketException {
      return LoadResult.connectionError;
    } on http.ClientException {
      return resultOfClientException();
    } on FormatException {
      return LoadResult.formatError;
    }
  }

  /// Get [DecryptResult] from db, and decrypt by [CryptoType].
  ///
  /// Returns `null` if the file isn't cached. If the file can't be decrypted,
  /// for example because the key is wrong, throws the error that decrypting
  /// threw, such as an `OperationError` of package:webcrypto. Use
  /// [loadAndDecrypt] to get that error as a [LoaderDecryptError] instead.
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

  /// Delete all files.
  /// Returns the amount of rows that were deleted.
  Future<int> deleteAll() => _resources.lease.run(
    (shared) async => (await shared.database).deleteAll(),
  );

  /// Delete files that belong to the [group].
  /// Returns the amount of rows that were deleted.
  Future<int> deleteGroup(String group) => _resources.lease.run(
    (shared) async => (await shared.database).deleteGroup(group),
  );

  /// Delete files older than the [base].
  /// Returns the amount of rows that were deleted.
  Future<int> deleteOldFiles(DateTime base) => _resources.lease.run(
    (shared) async => (await shared.database).deleteOldFiles(base),
  );

  /// Rebuilds the database file,
  /// repacking it into a minimal amount of disk space.
  Future<void> vacuum() => _resources.lease.run(
    (shared) async => (await shared.database).customStatement('vacuum;'),
  );

  /// Closes this loader.
  ///
  /// The loader first waits for its method calls that are running. Then the
  /// database is closed if no other loader shares it, and the client that the
  /// loader created, if any, is closed. The returned future completes when
  /// that is done.
  ///
  /// After this method has been called, the other methods of this loader
  /// throw a [StateError]. Calling [close] again returns the future of the
  /// first call.
  ///
  /// A loader that is garbage collected without [close] is closed by a
  /// finalizer. Dart doesn't guarantee that finalizers run, so call [close]
  /// when the loader is no longer needed.
  Future<void> close() {
    _finalizer.detach(_resources);
    return _resources.close();
  }
}

/// What a loader closes: its lease, and the client that it created.
final class _Resources {
  _Resources(this.lease, this._client);

  final DatabaseLease lease;
  final http.Client? _client;
  http.Client? _ownClient;
  Future<void>? _closed;

  /// The client to download with: the one that the loader was given, or else
  /// its own.
  http.Client get client => _client ?? (_ownClient ??= http.Client());

  /// Releases [lease], and then closes the loader's own client.
  Future<void> close() => _closed ??= _close();

  Future<void> _close() async {
    try {
      await lease.release();
    } finally {
      _ownClient?.close();
    }
  }
}

/// The bytes in [body], which must be a JSON array of integers from 0 to 255.
///
/// Throws a [FormatException] if [body] is anything else.
Uint8List _bytesFromJson(String body) {
  final Object? json = jsonDecode(body);
  if (json is! List<Object?>) {
    throw const FormatException('Expected a JSON array of bytes');
  }

  final bytes = Uint8List(json.length);
  for (var i = 0; i < json.length; i++) {
    final value = json[i];
    if (value is! int || value < 0 || value > 255) {
      throw FormatException('Expected a byte at index $i, but got $value');
    }
    bytes[i] = value;
  }
  return bytes;
}

/// The name of a downloaded file: the one that the `Content-Disposition`
/// header of [response] gives, or else the last segment of the path of [uri],
/// if it isn't empty.
String? _filename(http.Response response, Uri uri) {
  final disposition = response.headers['content-disposition'];
  if (disposition != null) {
    final filename = filenameFromContentDisposition(disposition);
    if (filename != null) {
      return filename;
    }
  }

  final segments = uri.pathSegments;
  if (segments.isEmpty || segments.last.isEmpty) {
    return null;
  }
  return segments.last;
}

/// extension
extension on CryptoType {
  /// Decrypt [Uint8List] and create [File].
  Future<DecryptResult> decrypt({
    required List<int> bytes,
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

    return (data: Uint8List.fromList(data), filename: filename);
  }
}
