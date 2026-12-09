import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:encrypt_file_loader/src/client_exception.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a ClientException is a connection error on the web, and a URL error '
      'on other platforms', () {
    expect(resultOfClientException(isWeb: true), LoadResult.connectionError);
    expect(resultOfClientException(isWeb: false), LoadResult.urlError);
  });
}
