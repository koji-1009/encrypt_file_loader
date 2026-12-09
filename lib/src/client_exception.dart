import 'package:encrypt_file_loader/src/result.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// The result of a `ClientException` of package:http that isn't a
/// `SocketException`: see [LoaderConnectionError] and [LoaderUrlError].
///
/// Tests pass [isWeb] to check both platforms.
LoadResult resultOfClientException({bool isWeb = kIsWeb}) =>
    isWeb ? LoadResult.connectionError : LoadResult.urlError;
