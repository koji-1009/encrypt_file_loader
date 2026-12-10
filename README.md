# encrypt_file_loader

[![pub package](https://img.shields.io/pub/v/encrypt_file_loader.svg)](https://pub.dev/packages/encrypt_file_loader) [![GitHub license](https://img.shields.io/github/license/koji-1009/encrypt_file_loader)](https://github.com/koji-1009/encrypt_file_loader/blob/main/LICENSE) [![Analyze](https://img.shields.io/github/actions/workflow/status/koji-1009/encrypt_file_loader/analyze.yml?branch=main&label=analyze)](https://github.com/koji-1009/encrypt_file_loader/actions/workflows/analyze.yml) [![codecov](https://codecov.io/gh/koji-1009/encrypt_file_loader/branch/main/graph/badge.svg)](https://codecov.io/gh/koji-1009/encrypt_file_loader)

encrypt_file_loader downloads encrypted files, caches them in a [drift](https://pub.dev/packages/drift) database, and decrypts them with [webcrypto](https://pub.dev/packages/webcrypto). It runs on Android, iOS, macOS, Linux, Windows and the web.

## Usage

```dart
import 'package:encrypt_file_loader/encrypt_file_loader.dart';

final loader = EncryptFileLoader();

final key = await AesCbcSecretKey.importRawKey(rawKey);
final result = await loader.loadAndDecrypt(
  key: 'https://example.com/file.bin',
  type: TypeAesCbc(key: key, iv: iv),
);
if (result case LoaderSuccess(:final data, :final filename)) {
  // Use the decrypted data.
}

// When the loader is no longer needed:
await loader.close();
```

The first call for a key fetches the file from the loader's [source](#using-your-own-source), by default the URL of the key over HTTP, and caches it without decrypting it. Every call decrypts the cached file, and the file is fetched again once it has [expired](#expiry). The package exports webcrypto, so its key classes need no other import.

## Encryption

`type` tells how the file is decrypted:

| `type`                                                         | Decrypted with                                                                     |
| -------------------------------------------------------------- | ---------------------------------------------------------------------------------- |
| `TypePlain()`                                                  | Nothing: the file isn't encrypted                                                  |
| `TypeAesCbc(key:, iv:)`                                        | `AesCbcSecretKey.decryptBytes`                                                     |
| `TypeAesCtr(key:, counter:, length:)`                          | `AesCtrSecretKey.decryptBytes`                                                     |
| `TypeAesGcm(key:, iv:, authTag:, additionalData:, tagLength:)` | `AesGcmSecretKey.decryptBytes`, after `authTag`, if given, is appended to the file |
| `TypeRsaOaep(key:, label:)`                                    | `RsaOaepPrivateKey.decryptBytes`                                                   |

## Files sent as JSON

By default, the bytes that the source fetches, such as the response body, are the file. If they are a JSON array of the file's bytes, such as `[12, 0, 255]`, pass `responseType: ResponseType.bodyText` to the call, which reads them before caching the file. One loader can read each file as its call says:

```dart
final result = await loader.loadAndDecrypt(
  key: 'https://example.com/file.json',
  type: TypeAesCbc(key: key, iv: iv),
  responseType: ResponseType.bodyText,
);
```

## Results

`loadAndDecrypt` returns one of these results:

| Result               | Meaning                                                                                                                                                                                         |
| -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `LoaderSuccess`      | The file was loaded and decrypted. It holds the decrypted `data` and the `filename`.                                                                                                            |
| `LoaderDecryptError` | The file was loaded, but it couldn't be decrypted, for example because the key is wrong. It holds the `error` that decrypting threw and its `stackTrace`.                                       |
| `LoaderFetchError`   | The file wasn't cached or had expired, and the source couldn't fetch it, or the fetched bytes weren't what `responseType` says, a `FormatException`. It holds the `error` and its `stackTrace`. |
| `LoaderEmpty`        | The file was loaded, but it was deleted from the cache before it was read.                                                                                                                      |

The `error` of a `LoaderFetchError` from the default source, an `HttpFileSource`, is one of these exceptions:

| `error`                    | Meaning                                                                                                                                                                             |
| -------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `HttpStatusException`      | The server responded with a status other than 200. It holds the `statusCode` and the `url`.                                                                                         |
| `FetchConnectionException` | No response was received, for example because the server couldn't be reached. It holds the `cause` that the client threw. On the web, this includes a blocked cross-origin request. |
| `FormatException`          | The key isn't a URL.                                                                                                                                                                |

Only files that were fetched are cached, so the next call for a key whose fetch failed fetches it again.

## Expiry

A source gives each file the time it expires, or none. Once a file has expired, `load` and `loadAndDecrypt` fetch it again, and `getData` returns `null` for it. A file that the source gives no expiry never expires.

By default, an `HttpFileSource`, which the loader uses without `source`, gives no expiry, so its files never expire. With `useCacheHeaders: true`, it takes the expiry from the response:

* `Cache-Control: no-store` or `no-cache` makes the file expire at once: it is decrypted, and the next call fetches it again.
* Otherwise, `Cache-Control: max-age`, less the `Age` of the response, gives the time the file is fresh.
* Otherwise, `Expires` gives the time it expires. An `Expires` that isn't a valid HTTP date makes the file expire at once.
* Without these headers, the file never expires.

```dart
final client = http.Client();
final loader = EncryptFileLoader(
  source: HttpFileSource(client, useCacheHeaders: true),
);
```

To give every file the same lifetime, whatever its source says, wrap the source in a `MaxAgeSource`:

```dart
final client = http.Client();
final loader = EncryptFileLoader(
  source: MaxAgeSource(HttpFileSource(client), const Duration(days: 7)),
);
```

## Managing the cache

* `load` fetches and caches a file without decrypting it. It returns `LoadCached` if the file was cached already and hadn't expired, `LoadDownloaded` if it was fetched, and `LoadFailed`, which holds the `error` and its `stackTrace`, if the source couldn't fetch it.
* `getData` decrypts a cached file, or returns `null` if the file isn't cached or has expired. Where `loadAndDecrypt` returns a `LoaderDecryptError`, `getData` throws the error.
* Each file is stored with the `group` of the call that fetched it, `'no_group'` by default. `deleteGroup` deletes the files of a group, `deleteOldFiles` the files cached at or before a time, `deleteExpired` the files that have expired, and `deleteAll` every file. Each returns how many files it deleted.
* `vacuum` rebuilds the database file to take as little disk space as possible. With [your own store](#using-your-own-store), it calls the store's `compact`.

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

## Using your own source

A loader fetches files from a `FileSource`, which takes a key and returns the file's bytes, its name and when it expires. Every constructor takes one as `source`. Without `source`, the loader uses an `HttpFileSource` with a `Client` from [http](https://pub.dev/packages/http) that the loader creates, uses for all of its fetches, and closes in `close()`.

`HttpFileSource` sends a GET request for the URL of the key. It takes the file name from the `Content-Disposition` header of the response, `filename*` before `filename`, or else from the last segment of the URL's path. A file name is only the part after the last `/` or `\`, and `null` if that is empty, `.` or `..`. With `useCacheHeaders: true`, it takes the expiry from the [caching headers](#expiry).

To use your own `Client`, for example a client that adds headers or timeouts, or `MockClient` from `package:http/testing.dart` in tests, pass it to an `HttpFileSource`. Add [http](https://pub.dev/packages/http) to your own `pubspec.yaml` to create one.

```dart
final client = http.Client();
final loader = EncryptFileLoader(source: HttpFileSource(client));

// When no loader uses the client anymore:
await loader.close();
client.close();
```

`HttpFileSource` throws a `FetchConnectionException` for every `ClientException`, which package:http throws when it fails to communicate with the server, for every `IOException`, such as a `HandshakeException`, and for every `TimeoutException`.

To fetch files from anywhere else, such as another HTTP client or cloud storage, implement `FileSource`. `fetch` throws an `Exception` when it can't fetch the file, which the loader returns as a `LoaderFetchError` or `LoadFailed`; the loader rethrows errors. For example, with [dio](https://pub.dev/packages/dio):

```dart
import 'dart:typed_data';

// dio has a ResponseType of its own.
import 'package:dio/dio.dart' as dio;
import 'package:encrypt_file_loader/encrypt_file_loader.dart';

class DioFileSource implements FileSource {
  const DioFileSource(this.client);

  final dio.Dio client;

  @override
  Future<SourceFile> fetch(String key) async {
    // Throws a DioException for a status other than 2xx.
    final response = await client.get<Uint8List>(
      key,
      options: dio.Options(responseType: dio.ResponseType.bytes),
    );
    return SourceFile(bytes: response.data!);
  }
}

final loader = EncryptFileLoader(source: DioFileSource(dio.Dio()));
```

* The loader doesn't close the client of a source: close it yourself when no loader uses it anymore.
* The source isn't part of the database settings, so loaders that share a database can use different sources.
* Loads of the same key that run at the same time, on loaders that share a cache and use equal sources, share one fetch, which stores the file with the `group` of the call that started it. Loads with different `responseType`s fetch separately. `HttpFileSource`s are equal when they use the same client and `useCacheHeaders`, and `MaxAgeSource`s when their sources are equal and their `maxAge` is the same. Each loader that you create without `source` has its own client, so its loads share fetches only with each other.

## Using your own store

`EncryptFileLoader.withStore` caches files in a `CacheStore` that you implement, instead of a drift database:

```dart
final store = MyCacheStore();
final loader = EncryptFileLoader.withStore(store);
```

* A store keeps `CachedFile`s by key: `get`, `put`, the `delete` methods and `compact`, which may do nothing.
* The loader decides whether a file has expired, so a store only keeps `CachedFile.expiresAt`.
* The loader doesn't close the store: close it, if it needs closing, after the loaders that use it are closed.
* Loaders created with the same store object share fetches.

## Web

Put `sqlite3.wasm` and `drift_worker.js` in your app's `web/` directory, or pass their URLs as `sqlite3Wasm` and `driftWorker`. `example/web` has copies of both files, and the [drift web documentation](https://drift.simonbinder.eu/platforms/web/#getting-started) describes how to get them.

## Migrating from 5.x

* The package requires Dart 3.13 and Flutter 3.47, instead of Dart 3.4 and Flutter 3.22.
* The package uses and exports webcrypto 0.6 instead of 0.5. Among its changes, `KeyPair` is now a record, `({T privateKey, S publicKey})`: see the [webcrypto changelog](https://pub.dev/packages/webcrypto/changelog).
* Call `close()` when a loader is no longer needed. Classes that implement `EncryptFileLoader` must add `close()`.
* The methods of a closed loader throw a `StateError`.
* The `url` argument of `loadAndDecrypt`, `load` and `getData` is now `key`. The default source reads it as a URL.
* `loadAndDecrypt` returns the new `LoaderDecryptError`, which holds the error and its stack trace, when the file can't be decrypted, instead of throwing.
* `LoaderFailed`, `LoaderConnectionError`, `LoaderUrlError` and `LoaderFormatError` are now one `LoaderFetchError`, which holds the exception that the source threw: an `HttpStatusException`, a `FetchConnectionException` or a `FormatException` from an `HttpFileSource`. Switches over `LoaderResult` that list every class must change.
* `LoadResult` is now a sealed class instead of an enum: `LoadResult.cached` is `LoadCached`, `LoadResult.load` is `LoadDownloaded`, and the failures are `LoadFailed`, which holds the exception.
* `TypePlain`, `TypeAesCbc`, `TypeAesCtr`, `TypeAesGcm` and `TypeRsaOaep` are now `final`: other classes can't extend or implement them.
* Failures that 5.x threw as a `ClientException` of package:http, which on the web is every failure to get a response, or as an `IOException`, such as a `HandshakeException`, are a `LoaderFetchError` with a `FetchConnectionException` now.
* Files can expire: a source gives each file an expiry, after which it is fetched again. The default source, as in 5.x, gives none, so its files are kept until they are deleted. Pass `HttpFileSource(client, useCacheHeaders: true)` to follow the caching headers of the responses, or wrap a source in a `MaxAgeSource`.
* The database gets the column `expires_at` when a loader first opens it. Files cached by 5.x never expire.
* With `ResponseType.bodyText`, a response that isn't a JSON array of integers from 0 to 255 is a `FormatException`. 5.x threw an error for other JSON values, and stored integers outside 0 to 255 cut to their lowest 8 bits. Numbers such as `1.0` count as integers.
* The file name comes from the `Content-Disposition` header of the response when it gives one. 5.x looked the header up by a name that package:http doesn't use, so it always took the last segment of the URL's path: it threw a `StateError` when the path was empty, and gave an empty name when the path ended in `/`. Both now give `null`, as do the names `.` and `..`, and a file name is only the part after the last `/` or `\`.
* On the web, the drift worker is now `drift_worker.js` instead of `drift_worker.dart.js`, and `sqlite3.wasm` must match sqlite3 3.x. Copy both files from `example/web`, or get them as the drift web documentation describes.
* The cache that 4.x stored in IndexedDB on the web is no longer imported, so those files are downloaded again.
* `sqlite3_flutter_libs` is no longer used: SQLite comes from the build hooks of sqlite3 3.x.
* On Android, iOS, macOS, Linux and Windows, the database now runs in a background isolate.
