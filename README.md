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
* Loaders created with the same `name` share one database connection, and loaders created with the same executor share that executor. Creating several loaders is cheap.
* `close()` closes the loader. The database is closed when the last loader that shares it is closed. Wait for the loader's other calls to finish before closing it.
* After `close()`, the other methods of the loader throw a `StateError`, and calling `close()` again returns the result of the first call. Create a new loader to use the cache again.
* Loaders in different isolates don't share a connection. To share one database across isolates, see [Using your own drift executor](#using-your-own-drift-executor).
* In debug builds, drift prints a warning when databases with different names are open at the same time. They use separate connections, so the warning is expected in that case.

## Configuring the database

| Argument            | Platforms                           | Default                 | Description                                                                                                                          |
| ------------------- | ----------------------------------- | ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| `name`              | All                                 | `'encrypt_file_loader'` | The name of the database. On Android, iOS, macOS, Linux and Windows, the file is `name.sqlite`. Use letters, digits and underscores. |
| `databaseDirectory` | Android, iOS, macOS, Linux, Windows | `getTemporaryDirectory` | The directory of the database file.                                                                                                  |
| `sqlite3Wasm`       | Web                                 | `sqlite3.wasm`          | The URL of the SQLite WebAssembly module, relative to the app's base URL.                                                            |
| `driftWorker`       | Web                                 | `drift_worker.js`       | The URL of the drift worker, relative to the app's base URL.                                                                         |

```dart
final loader = EncryptFileLoader(
  name: 'my_cache',
  databaseDirectory: getApplicationSupportDirectory,
);
```

The default directory is a temporary directory, which the operating system may clear to free up space. To keep the cache, pass another directory, such as `getApplicationSupportDirectory` from [path_provider](https://pub.dev/packages/path_provider).

Create all loaders with the same `name` with equal arguments: if a loader for that name is open and its arguments differ, the constructor throws a `StateError`. Pass the same function as `databaseDirectory` each time, such as a `path_provider` function or a top-level function, because two function literals are never equal, even with the same body.

## Using your own drift executor

`EncryptFileLoader.withExecutor` uses a drift `QueryExecutor` that you create. Add [drift](https://pub.dev/packages/drift), and [drift_flutter](https://pub.dev/packages/drift_flutter) if you use it, to your own `pubspec.yaml`.

In tests, use an in-memory database:

```dart
import 'package:drift/native.dart';

final loader = EncryptFileLoader.withExecutor(NativeDatabase.memory());
```

To share one database across isolates, open it with `driftDatabase` and `shareAcrossIsolates` in every isolate:

```dart
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';

final loader = EncryptFileLoader.withExecutor(
  driftDatabase(
    name: 'encrypt_file_loader',
    native: const DriftNativeOptions(
      databaseDirectory: getTemporaryDirectory,
      shareAcrossIsolates: true,
    ),
    web: DriftWebOptions(
      sqlite3Wasm: Uri.parse('sqlite3.wasm'),
      driftWorker: Uri.parse('drift_worker.js'),
    ),
  ),
);
```

The loader takes ownership of the executor:

* Loaders created with the same executor object share it. The executor is closed when the last of them is closed, even if none of them was used.
* Don't close the executor yourself, don't reuse it after its loaders are closed, and don't use it for another drift database: the loader creates its own table in it.
* An executor from `driftDatabase` starts opening the database as soon as it is created.
* Don't open the same database file with both `EncryptFileLoader()` and `EncryptFileLoader.withExecutor`: that opens two connections to one file, which is not supported.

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
* Without `client`, each download uses a new client, as `http.get` does.
* The client isn't part of the database settings, so loaders that share a database can use different clients.

## Web

If you want to run on the web, you need to read [drift web doc](https://drift.simonbinder.eu/platforms/web/). Especially when using wasm, refer to [Getting started](https://drift.simonbinder.eu/platforms/web/#getting-started).
Put `sqlite3.wasm` and `drift_worker.js` in your app's `web/` directory, or pass their URLs as `sqlite3Wasm` and `driftWorker`.
There is a sample that works on the web in the example directory, and `example/web` has working copies of both files.

## Migrating from 5.x

* Call `close()` when a loader is no longer needed. Classes that implement `EncryptFileLoader` must add `close()`.
* The methods of a closed loader throw a `StateError`.
* On the web, the drift worker is now `drift_worker.js` instead of `drift_worker.dart.js`, and `sqlite3.wasm` must match sqlite3 3.x. Copy both files from `example/web`, or get them as the drift web documentation describes.
* The cache that 4.x stored in IndexedDB on the web is no longer imported, so those files are downloaded again.
* `sqlite3_flutter_libs` is no longer used: SQLite comes from the build hooks of sqlite3 3.x.
* On Android, iOS, macOS, Linux and Windows, the database now runs in a background isolate.
