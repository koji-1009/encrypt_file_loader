import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a FetchConnectionException shows its cause', () {
    expect(
      const FetchConnectionException().toString(),
      'FetchConnectionException',
    );
    expect(
      const FetchConnectionException('timed out').toString(),
      'FetchConnectionException: timed out',
    );
  });
}
