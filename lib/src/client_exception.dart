import 'package:encrypt_file_loader/src/result.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// The result of a download that failed with a `ClientException` of
/// package:http, other than one that is also a `SocketException`.
///
/// On the web, the browser reports every failure to get a response, such as
/// a network error or a blocked cross-origin request, as a `ClientException`,
/// so it is a [LoadResult.connectionError]. On other platforms, such failures
/// are a `SocketException`, and a `ClientException` means that the response
/// wasn't valid HTTP: a [LoadResult.urlError].
///
/// Tests pass [isWeb] to check both platforms.
LoadResult resultOfClientException({bool isWeb = kIsWeb}) =>
    isWeb ? LoadResult.connectionError : LoadResult.urlError;
