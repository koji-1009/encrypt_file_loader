# encrypt_file_loader

encrypt_file_loader downloads and saves the encrypted file. It can then set the key and decrypt the file.

Decrypt using [webcrypto](https://pub.dev/packages/webcrypto).
The DB is created by [drift](https://pub.dev/packages/drift). If you want to use web support, check the following [link](https://drift.simonbinder.eu/web/).

## Usage

```dart
final loader = EncryptFileLoader();

final result = await loader.loadAndDecrypt(
  url: 'https://example.com/file.json',
  type: TypeAesCbc(key: key, iv: iv),
);
if (result case LoaderSuccess(:final data)) {
  // Use the decrypted data.
}

// When the loader is no longer needed:
await loader.close();
```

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
| `databaseDirectory` | Android, iOS, macOS, Linux, Windows | `getTemporaryDirectory` | The directory of the database file.                                                                                                      |
| `sqlite3Wasm`       | Web                                 | `sqlite3.wasm`          | The URL of the SQLite WebAssembly module, relative to the app's base URL.                                                                |
| `driftWorker`       | Web                                 | `drift_worker.js`       | The URL of the drift worker, relative to the app's base URL.                                                                             |

```dart
final loader = EncryptFileLoader(
  name: 'my_cache',
  databaseDirectory: getApplicationSupportDirectory,
);
```

The default directory is meant for caches of downloaded files, and the operating system may clear it to free up space. To keep the cache, pass another directory, such as `getApplicationSupportDirectory` from [path_provider](https://pub.dev/packages/path_provider).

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

Both constructors take a `Client` from [http](https://pub.dev/packages/http) as `client`, for example a client that adds headers or timeouts, or `MockClient` from `package:http/testing.dart` in tests. Add [http](https://pub.dev/packages/http) to your own `pubspec.yaml` to create one.

```dart
final client = http.Client();
final loader = EncryptFileLoader(client: client);

// When no loader uses the client anymore:
await loader.close();
client.close();
```

* The loader doesn't close the client: close it yourself when no loader uses it anymore.
* Without `client`, the loader creates its own client, uses it for all of its downloads, and closes it in `close()`.
* The client isn't part of the database settings, so loaders that share a database can use different clients.
* Loads of the same URL that run at the same time, on loaders that share a database and use the same client, share one download. Each loader that you create without `client` has its own client, so its loads share downloads only with each other.

## Web

If you want to run on the web, you need to read [drift web doc](https://drift.simonbinder.eu/platforms/web/). Especially when using wasm, refer to [Getting started](https://drift.simonbinder.eu/platforms/web/#getting-started).
Put `sqlite3.wasm` and `drift_worker.js` in your app's `web/` directory, or pass their URLs as `sqlite3Wasm` and `driftWorker`.
There is a sample that works on the web in the example directory, and `example/web` has working copies of both files.

## Migrating from 5.x

* Call `close()` when a loader is no longer needed. Classes that implement `EncryptFileLoader` must add `close()`.
* The methods of a closed loader throw a `StateError`.
* `loadAndDecrypt` returns the new `LoaderDecryptError`, which holds the error and its stack trace, when the file can't be decrypted, instead of throwing. Switches over `LoaderResult` that list every class must add it.
* Failures that 5.x threw as a `ClientException` of package:http are results now. On the web, where the browser reports every failure to get a response that way, they are a `LoaderConnectionError`. On other platforms, they are a `LoaderUrlError`, for example when the response isn't valid HTTP.
* With `ResponseType.bodyText`, a response that isn't a JSON array of integers from 0 to 255 is a `LoaderFormatError`. 5.x threw an error for other JSON values, and stored integers outside 0 to 255 cut to their lowest 8 bits.
* On the web, the drift worker is now `drift_worker.js` instead of `drift_worker.dart.js`, and `sqlite3.wasm` must match sqlite3 3.x. Copy both files from `example/web`, or get them as the drift web documentation describes.
* The cache that 4.x stored in IndexedDB on the web is no longer imported, so those files are downloaded again.
* `sqlite3_flutter_libs` is no longer used: SQLite comes from the build hooks of sqlite3 3.x.
* On Android, iOS, macOS, Linux and Windows, the database now runs in a background isolate.
