@TestOn('vm')
library;

import 'package:encrypt_file_loader/src/drift/legacy_web_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('nothing is restored outside the web', () async {
    expect(await restoreLegacyWebCache('encrypt_file_loader'), isNull);
  });
}
