# encrypt_file_loader

encrypt_file_loader downloads encrypted files, caches them in a [drift](https://pub.dev/packages/drift) database, and decrypts them with [webcrypto](https://pub.dev/packages/webcrypto). It runs on Android, iOS, macOS, Linux, Windows and the web.

## Usage

```dart
import 'package:encrypt_file_loader/encrypt_file_loader.dart';

final loader = EncryptFileLoader();

final key = await AesCbcSecretKey.importRawKey(rawKey);
final result = await loader.loadAndDecrypt(
  url: 'https://example.com/file.bin',
  type: TypeAesCbc(key: key, iv: iv),
);
if (result case LoaderSuccess(:final data, :final filename)) {
  // Use the decrypted data.
}

// When the loader is no longer needed:
await loader.close();
```

The first call for a URL downloads the file and caches it without decrypting it, and every call decrypts the cached file. The package exports webcrypto, so its key classes need no other import.

## Encryption

`type` tells how the file is decrypted:

| `type`                                                         | Decrypted with                                                                     |
| -------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| `TypePlain()`                                                  | Nothing: the file isn't encrypted                                                  |
| `TypeAesCbc(key:, iv:)`                                        | `AesCbcSecretKey.decryptBytes`                                                     |
| `TypeAesCtr(key:, counter:, length:)`                          | `AesCtrSecretKey.decryptBytes`                                                     |
| `TypeAesGcm(key:, iv:, authTag:, additionalData:, tagLength:)` | `AesGcmSecretKey.decryptBytes`, after `authTag`, if given, is appended to the file |
| `TypeRsaOaep(key:, label:)`                                    | `RsaOaepPrivateKey.decryptBytes`                                                   |

By default, the response body is the file. If the server sends the file as a JSON array of its bytes, such as `[12, 0, 255]`, pass `responseType: ResponseType.bodyText`.

## Results

`loadAndDecrypt` returns one of these results:

| Result                  | Meaning                                                                                                                                                                                                                |
| ----------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `LoaderSuccess`         | The file was loaded and decrypted. It holds the decrypted `data` and the `filename`.                                                                                                                                   |
| `LoaderDecryptError`    | The file was loaded, but it couldn't be decrypted, for example because the key is wrong. It holds the `error` that decrypting threw and its `stackTrace`.                                                              |
| `LoaderFailed`          | The server responded with a status other than 200.                                                                                                                                                                     |
| `LoaderConnectionError` | The [fetcher](#using-your-own-http-client) received no response, for example because the server couldn't be reached, and threw a `FetchConnectionException`. On the web, this includes a blocked cross-origin request. |
| `LoaderUrlError`        | The fetcher threw an exception other than a `FetchConnectionException` or a `FormatException`.                                                                                                                         |
| `LoaderFormatError`     | A `FormatException`, for example because a response read with `ResponseType.bodyText` isn't a JSON array of integers from 0 to 255.                                                                                    |
| `LoaderEmpty`           | The file was loaded, but it was deleted from the cache before it was read.                                                                                                                                             |

Only files that were downloaded are cached, so the next call for a URL whose download failed downloads it again.

## Managing the cache

* `load` downloads and caches a file without decrypting it. It returns `LoadResult.cached` if the file was cached already, `LoadResult.load` if it was downloaded, and otherwise the failure that matches one of the results above.
* `getData` decrypts a cached file, or returns `null` if the file isn't cached. Where `loadAndDecrypt` returns a `LoaderDecryptError`, `getData` throws the error.
* The file name comes from the `Content-Disposition` header of the response, `filename*` before `filename`, or else from the last segment of the URL's path. It is only the part after the last `/` or `\`, and `null` if that is empty, `.` or `..`.
* Each file is stored with the `group` of the call that downloaded it, `'no_group'` by default. `deleteGroup` deletes the files of a group, `deleteOldFiles` the files cached at or before a time, and `deleteAll` every file. Each returns how many files it deleted.
* `vacuum` rebuilds the database file to take as little disk space as possible.

## Lifecycle

* The database is opened by the first method call that needs it, not by the constructor.
* Loaders that use the same database share one connection to it, and loaders created with the same executor share that executor. Creating several loaders is cheap.
* `close()` waits for the loader's calls that are running, and then closes the loader. The database is closed when the last loader that shares it is closed.
* After `close()`, the other methods of the loader throw a `StateError`, and calling `close()` again returns the result of the first call. Create a new loader to use the cache again.
* A loader that is garbage collected without `close()` is closed by a finalizer. Dart doesn't guarantee that finalizers run, so call `close()` when a loader is no longer needed.
* Loaders in different isolates use separate connections. A connection that a loader opens waits up to 5 seconds for the locks that other connections hold on the same file, so these loaders can use one database at the same time. To share one connection across isolates instead, see [Using your own drift executor](#using-your-own-drift-executor).

## Configuring the database

| Argument            | Platforms                           | Default                 | Description                                                                                                                              |
| ------------------- | ----------------------------------- | ----------------------- | ---------------------------------------------------------------------------------------------------------------------------------------- |
| `name`              | All                                 | `'encrypt_file_loader'` | The name of the database, made of letters, digits and underscores. On Android, iOS, macOS, Linux and Windows, the file is `name.sqlite`. |
| `databaseDirectory` | Android, iOS, macOS, Linux, Windows | `getTemporaryDirectory` | The directory of the database file, which must exist.                                                                                    |
| `sqlite3Wasm`       | Web                                 | `sqlite3.wasm`          | The URL of the SQLite WebAssembly module, relative to the app's base URL.                                                                |
| `driftWorker`       | Web                                 | `drift_worker.js`       | The URL of the drift worker, relative to the app's base URL.                                                                             |

```dart
final loader = EncryptFileLoader(
  name: 'my_cache',
  databaseDirectory: getApplicationSupportDirectory,
);
```

The operating system may clear the default directory to free up space. To keep the cache, pass another directory, such as `getApplicationSupportDirectory` from [path_provider](https://pub.dev/packages/path_provider).

On Android, iOS, macOS, Linux and Windows, loaders whose `name` and `databaseDirectory` give the same file share one database, whichever functions they pass as `databaseDirectory`. On the web, loaders with the same `name` share one database. They must use the same `sqlite3Wasm` and `driftWorker`, or the methods of the later loaders throw a `StateError`.

## Using your own drift executor

`EncryptFileLoader.withExecutor` uses a drift `QueryExecutor` that you create. Add [drift](https://pub.dev/packages/drift), and [drift_flutter](https://pub.dev/packages/drift_flutter) if you use it, to your own `pubspec.yaml`.

In tests, use an in-memory database:

```dart
import 'package:drift/native.dart';

final executor = NativeDatabase.memory();
final loader = EncryptFileLoader.withExecutor(executor);

// When no loader uses the executor anymore:
await loader.close();
await executor.close();
```

To share one database across isolates, open it with `driftDatabase` and `shareAcrossIsolates` in every isolate:

```dart
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

final executor = driftDatabase(
  name: 'encrypt_file_loader',
  native: DriftNativeOptions(
    databaseDirectory: getTemporaryDirectory,
    shareAcrossIsolates: true,
    // Wait up to 5 seconds for the locks of other connections to the file.
    setup: (database) => database.execute('PRAGMA busy_timeout = 5000;'),
  ),
  web: DriftWebOptions(
    sqlite3Wasm: Uri.parse('sqlite3.wasm'),
    driftWorker: Uri.parse('drift_worker.js'),
  ),
);
final loader = EncryptFileLoader.withExecutor(executor);
```

* Loaders created with the same executor object share its database.
* The loader doesn't close the executor: close it after the loaders that use it are closed.
* Don't use the executor for another drift database: the loader creates its own table in it, and drift runs the migrations of a database only when its executor is opened.
* When the loader opens the executor, it makes the executor wait up to 5 seconds for the locks of other connections to the same file, unless the executor already has a busy timeout. drift reads the schema version before that, so if other connections, such as one that `EncryptFileLoader()` opens, may lock the file, set the timeout in `setup`, as in the example above.

## Using your own HTTP client

A loader downloads files with a `FileFetcher`, which sends a GET request and returns the status code, the body and the `Content-Disposition` header of the response. Both constructors take one as `fetcher`. Without `fetcher`, the loader uses an `HttpFileFetcher` with a `Client` from [http](https://pub.dev/packages/http) that the loader creates, uses for all of its downloads, and closes in `close()`.

To use your own `Client`, for example a client that adds headers or timeouts, or `MockClient` from `package:http/testing.dart` in tests, pass it in an `HttpFileFetcher`. Add [http](https://pub.dev/packages/http) to your own `pubspec.yaml` to create one.

```dart
final client = http.Client();
final loader = EncryptFileLoader(fetcher: HttpFileFetcher(client));

// When no loader uses the client anymore:
await loader.close();
client.close();
```

`HttpFileFetcher` throws a `FetchConnectionException` for every `ClientException`, which package:http throws when it fails to communicate with the server, for every `IOException`, such as a `HandshakeException`, and for every `TimeoutException`.

To use another HTTP client, implement `FileFetcher`. `get` returns the response whatever its status code, and throws a `FetchConnectionException` when no response was received. The loader returns a `FormatException` as a `LoaderFormatError` and any other exception as a `LoaderUrlError`, and it rethrows errors. For example, with [dio](https://pub.dev/packages/dio):

```dart
import 'dart:typed_data';

// dio has a ResponseType of its own.
import 'package:dio/dio.dart' as dio;
import 'package:encrypt_file_loader/encrypt_file_loader.dart';

class DioFileFetcher implements FileFetcher {
  const DioFileFetcher(this.client);

  final dio.Dio client;

  @override
  Future<FetchResponse> get(Uri url) async {
    try {
      final response = await client.getUri<Uint8List>(
        url,
        options: dio.Options(
          responseType: dio.ResponseType.bytes,
          validateStatus: (_) => true,
        ),
      );
      return FetchResponse(
        statusCode: response.statusCode!,
        bodyBytes: response.data!,
        contentDisposition: response.headers.value('content-disposition'),
      );
    } on dio.DioException catch (error) {
      switch (error.type) {
        case dio.DioExceptionType.connectionTimeout ||
            dio.DioExceptionType.sendTimeout ||
            dio.DioExceptionType.receiveTimeout ||
            dio.DioExceptionType.connectionError:
          throw FetchConnectionException(error);
        default:
          rethrow;
      }
    }
  }
}

final loader = EncryptFileLoader(fetcher: DioFileFetcher(dio.Dio()));
```

* The loader doesn't close the client of a fetcher: close it yourself when no loader uses it anymore.
* The fetcher isn't part of the database settings, so loaders that share a database can use different fetchers.
* Loads of the same URL that run at the same time, on loaders that share a database and use equal fetchers, share one download, which stores the file with the `responseType` and `group` of the call that started it. `HttpFileFetcher`s are equal when they use the same client. Each loader that you create without `fetcher` has its own client, so its loads share downloads only with each other.

## Web

Put `sqlite3.wasm` and `drift_worker.js` in your app's `web/` directory, or pass their URLs as `sqlite3Wasm` and `driftWorker`. `example/web` has copies of both files, and the [drift web documentation](https://drift.simonbinder.eu/platforms/web/#getting-started) describes how to get them.

## Migrating from 5.x

* Call `close()` when a loader is no longer needed. Classes that implement `EncryptFileLoader` must add `close()`.
* The methods of a closed loader throw a `StateError`.
* `loadAndDecrypt` returns the new `LoaderDecryptError`, which holds the error and its stack trace, when the file can't be decrypted, instead of throwing. Switches over `LoaderResult` that list every class must add it.
* Failures that 5.x threw as a `ClientException` of package:http, which on the web is every failure to get a response, or as an `IOException`, such as a `HandshakeException`, are a `LoaderConnectionError` now.
* With `ResponseType.bodyText`, a response that isn't a JSON array of integers from 0 to 255 is a `LoaderFormatError`. 5.x threw an error for other JSON values, and stored integers outside 0 to 255 cut to their lowest 8 bits. Numbers such as `1.0` count as integers.
* The file name comes from the `Content-Disposition` header of the response when it gives one. 5.x looked the header up by a name that package:http doesn't use, so it always took the last segment of the URL's path: it threw a `StateError` when the path was empty, and gave an empty name when the path ended in `/`. Both now give `null`, as do the names `.` and `..`, and a file name is only the part after the last `/` or `\`.
* On the web, the drift worker is now `drift_worker.js` instead of `drift_worker.dart.js`, and `sqlite3.wasm` must match sqlite3 3.x. Copy both files from `example/web`, or get them as the drift web documentation describes.
* The cache that 4.x stored in IndexedDB on the web is no longer imported, so those files are downloaded again.
* `sqlite3_flutter_libs` is no longer used: SQLite comes from the build hooks of sqlite3 3.x.
* On Android, iOS, macOS, Linux and Windows, the database now runs in a background isolate.
