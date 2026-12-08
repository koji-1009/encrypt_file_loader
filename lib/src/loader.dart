import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show QueryExecutor;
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
/// Downloaded files are cached in a drift database. Loaders created with
/// [EncryptFileLoader.new] and the same `name` share one database, and loaders
/// created with [EncryptFileLoader.withExecutor] and the same executor share
/// that executor's database. Call [close] when a loader is no longer needed:
/// the database is closed when the last loader that shares it is closed.
///
/// After [close] has been called, the other methods of this loader throw a
/// [StateError].
///
/// Files are downloaded with package:http. Pass a `client` to either
/// constructor to use your own `Client`, which the loader doesn't close.
class EncryptFileLoader {
  /// Creates a loader that caches files in the database called [name].
  ///
  /// The database is opened by the first method call that needs it, not by
  /// this constructor. Loaders with the same [name] share one connection.
  /// Create them all with equal arguments: if a loader for [name] is open and
  /// its arguments differ from these, this constructor throws a [StateError].
  /// For [databaseDirectory], pass the same function each time, such as a
  /// `path_provider` function or a top-level function; two function literals
  /// are never equal, even with the same body.
  ///
  /// On Android, iOS, macOS, Linux and Windows, the database is the file
  /// `name.sqlite` in the directory returned by [databaseDirectory]. The
  /// default, [getTemporaryDirectory], is a directory the operating system may
  /// clear to free up space.
  ///
  /// On the web, [name] is the name of the database in the browser's storage,
  /// and the database is opened with the SQLite WebAssembly module at
  /// [sqlite3Wasm] and the drift worker at [driftWorker], which default to
  /// `sqlite3.wasm` and `drift_worker.js` relative to the app's base URL.
  /// [databaseDirectory] is ignored on the web; [sqlite3Wasm] and
  /// [driftWorker] are ignored on other platforms.
  ///
  /// Use letters, digits and underscores in [name]. Throws an [ArgumentError]
  /// if [name] is empty.
  ///
  /// Files are downloaded with `client`, or, if it is `null`, with a new
  /// client of package:http for each download, as `http.get` does. The loader
  /// doesn't close `client`: close it yourself when no loader uses it anymore.
  /// `client` isn't part of the database settings, so loaders that share a
  /// database can use different clients.
  EncryptFileLoader({
    String name = 'encrypt_file_loader',
    Future<Directory> Function() databaseDirectory = getTemporaryDirectory,
    Uri? sqlite3Wasm,
    Uri? driftWorker,
    this._client,
  }) : _lease = DatabaseLease.named((
         name: name,
         databaseDirectory: databaseDirectory,
         sqlite3Wasm: sqlite3Wasm ?? Uri.parse('sqlite3.wasm'),
         driftWorker: driftWorker ?? Uri.parse('drift_worker.js'),
       ));

  /// Creates a loader that caches files in a database running on [executor].
  ///
  /// Use this to give the loader an in-memory database in tests, such as
  /// `NativeDatabase.memory()` from `package:drift/native.dart`, or to open
  /// the database yourself, for example with `driftDatabase` from
  /// `package:drift_flutter` and options that [EncryptFileLoader.new] doesn't
  /// offer, such as `DriftNativeOptions.shareAcrossIsolates`.
  ///
  /// The loader takes ownership of [executor]. Loaders created with the same
  /// [executor] object share it, and [executor] is closed when the last of
  /// them is closed, even if none of them was used. Don't close [executor]
  /// yourself, don't reuse it afterwards, and don't use it for anything else,
  /// such as another drift database: the loader creates its own table in it.
  ///
  /// Files are downloaded with `client`, or, if it is `null`, with a new
  /// client of package:http for each download, as `http.get` does. The loader
  /// doesn't close `client`: close it yourself when no loader uses it anymore.
  EncryptFileLoader.withExecutor(QueryExecutor executor, {this._client})
    : _lease = DatabaseLease.executor(executor);

  final DatabaseLease _lease;
  final http.Client? _client;

  Future<LoaderResult> loadAndDecrypt({
    required String url,
    required CryptoType type,
    ResponseType responseType = ResponseType.bodyBytes,
    String group = 'no_group',
  }) async {
    final result = await load(
      url: url,
      group: group,
      responseType: responseType,
    );
    switch (result) {
      case LoadResult.cached:
      case LoadResult.load:
        final result = await getData(url: url, type: type);
        if (result == null) {
          return const LoaderEmpty();
        }

        return LoaderSuccess(data: result.data, filename: result.filename);
      case LoadResult.failed:
        return const LoaderFailed();
      case LoadResult.connectionError:
        return const LoaderConnectionError();
      case LoadResult.urlError:
        return const LoaderUrlError();
      case LoadResult.formatError:
        return const LoaderFormatError();
    }
  }

  /// Load file from server or internal db.
  ///
  /// The file name is taken from the `Content-Disposition` header of the
  /// response, or else from the last segment of the URL's path.
  Future<LoadResult> load({
    required String url,
    ResponseType responseType = ResponseType.bodyBytes,
    String group = 'no_group',
  }) async {
    final cache = await (await _lease.database).getFile(url);
    if (cache != null) {
      return LoadResult.cached;
    }

    try {
      final uri = Uri.parse(url);
      final client = _client;
      final response = client == null
          ? await http.get(uri)
          : await client.get(uri);
      if (response.statusCode == 200) {
        final entry = createEntity(
          url: url,
          group: group,
          bytes: switch (responseType) {
            ResponseType.bodyBytes => response.bodyBytes,
            ResponseType.bodyText => Uint8List.fromList(
              (jsonDecode(response.body) as List).cast<int>(),
            ),
          },
          filename: _filename(response, uri),
        );
        await (await _lease.database).insertCache(entry);

        return LoadResult.load;
      }
    } on SocketException {
      return LoadResult.connectionError;
    } on http.ClientException {
      return LoadResult.urlError;
    } on FormatException {
      return LoadResult.formatError;
    }

    return LoadResult.failed;
  }

  /// Get [DecryptResult] from db, and decrypt by [CryptoType].
  Future<DecryptResult?> getData({
    required String url,
    required CryptoType type,
  }) async {
    final cache = await (await _lease.database).getFile(url);
    if (cache == null) {
      return null;
    }

    return type.decrypt(bytes: cache.bytes, filename: cache.filename);
  }

  /// Delete all files.
  /// Returns the amount of rows that were deleted.
  Future<int> deleteAll() async {
    return await (await _lease.database).deleteAll();
  }

  /// Delete files that belong to the [group].
  /// Returns the amount of rows that were deleted.
  Future<int> deleteGroup(String group) async {
    return await (await _lease.database).deleteGroup(group);
  }

  /// Delete files older than the [base].
  /// Returns the amount of rows that were deleted.
  Future<int> deleteOldFiles(DateTime base) async {
    return await (await _lease.database).deleteOldFiles(base);
  }

  /// Rebuilds the database file,
  /// repacking it into a minimal amount of disk space.
  Future<void> vacuum() async {
    await (await _lease.database).customStatement('vacuum;');
  }

  /// Closes this loader.
  ///
  /// The database is closed when the last loader that shares it is closed;
  /// for loaders created with [EncryptFileLoader.withExecutor], that closes
  /// the executor. The returned future completes when that is done, or right
  /// away if other loaders still use the database. Loaders that are never
  /// closed keep their database open.
  ///
  /// After this method has been called, the other methods of this loader
  /// throw a [StateError]. Calling [close] again returns the future of the
  /// first call. Wait for this loader's other futures before calling [close]:
  /// operations still running when the database closes may fail.
  Future<void> close() => _lease.release();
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
