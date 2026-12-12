## [6.0.0] - 2026-12-12

See [Migrating from 5.x](https://github.com/koji-1009/encrypt_file_loader#migrating-from-5x) in the README.

### Breaking changes

* Require Dart 3.14 and Flutter 3.50.
* Use and export webcrypto 0.6.
* Rename the `url` argument of `loadAndDecrypt`, `load` and `getData` to `key`.
* Add `close()`. The methods of a closed loader throw a `StateError`.
* Return `LoaderDecryptError` from `loadAndDecrypt` when the file can't be decrypted, instead of throwing.
* Replace `LoaderFailed`, `LoaderConnectionError`, `LoaderUrlError` and `LoaderFormatError` with `LoaderFetchError`, which holds the exception that the source threw.
* Make `LoadResult` a sealed class: `LoadCached`, `LoadDownloaded` and `LoadFailed`.
* Make the `CryptoType` subclasses `final`.
* With `ResponseType.bodyText`, return a `FormatException` for a response that isn't a JSON array of integers from 0 to 255.
* Return a `FormatException` for a key that isn't an `http` or `https` URL with a host, instead of throwing an `ArgumentError`. On the web, a URL without a scheme is still fetched.
* Keep, in `deleteOldFiles`, the files cached in the same second as the time, which may have been cached after it.
* On the web, use `drift_worker.js` instead of `drift_worker.dart.js`, and `sqlite3.wasm` of sqlite3 3.x. Stop importing the cache that 4.x stored in IndexedDB.
* Stop using `sqlite3_flutter_libs`. drift_flutter, which the package uses, requires `sqlite3_flutter_libs` 0.6 and sqlite3 3.x.

### Features

* Fetch files from a `FileSource`: `HttpFileSource` by default, or your own.
* Let files expire: `HttpFileSource(useCacheHeaders: true)` follows the caching headers, and `MaxAgeSource` gives every file the same lifetime. Add `deleteExpired`.
* Cache files in a drift database on your own executor with `EncryptFileLoader.withExecutor`, or in your own `CacheStore` with `EncryptFileLoader.withStore`.
* Configure the database with `name`, `databaseDirectory`, `sqlite3Wasm` and `driftWorker`.
* Share one database connection between loaders, and one fetch between concurrent loads of the same key.
* Wait up to 5 seconds for the locks of other connections to the database file.
* Export `CryptoType`.

### Fixes

* Read the file name from the `Content-Disposition` header, and keep only the last component of a file name.
* Return `FetchConnectionException` for a `ClientException`, an `IOException` or a `TimeoutException` of the client, including on the web.
* Read numbers such as `1.0` in a `bodyText` response as bytes on every platform.
* Run the database in a background isolate on Android, iOS, macOS, Linux and Windows.

## [5.0.0] - 2024-12-08

* Renew wasm support

## [4.1.0] - 2024-03-24

* Dart 3.3

## [4.0.0] - 2023-07-17

* Flutter 3.10.0
* Dart 3
* Use drift
* Remove freezed
* Update http

## [4.0.0-dev.2] - 2022-11-25

* export `CachesSchema`

## [4.0.0-dev.1] - 2022-11-24

* Flutter 3.3
* Add Isar
* Remove Drift

## [3.0.0] - 2022-08-19.

* Flutter 3.0
* Drift v2
* Freezed v2
* WebCrypto 0.5.3
* Enable IndexedDB

## [2.2.1] - 2022-03-04.

* export webcrypto lib

## [2.2.0] - 2022-03-04.

* Flutter 2.10.0
* Support Drift 1.14.0

## [2.1.1] - 2021-12-16.

* remove pubspec.lock

## [2.1.0] - 2021-12-14.

* Flutter 2.8.0

## [2.0.2] - 2021-12-06.

* Fix web issue

## [2.0.1] - 2021-11-18.

* freezed 1.0.0

## [2.0.0] - 2021-11-08.

* Migrate to drift from moor

## [1.2.1] - 2021-11-08.

* Update dependencies

## [1.2.0] - 2021-10-12.

* Change DB storage directory to cache

## [1.1.0] - 2021-10-03.

* Flutter 2.5.0

## [1.0.0] - 2021-07-21.

* initial release
