@TestOn('browser')
library;

import 'dart:typed_data';

// 4.x stored its database with DriftWebStorage, which is deprecated.
// ignore: deprecated_member_use
import 'package:drift/web.dart' show DriftWebStorage;
import 'package:encrypt_file_loader/src/drift/legacy_web_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the database that 4.x stored in IndexedDB is restored', () async {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final storage = await DriftWebStorage.indexedDbIfSupported('stored_by_4_x');
    await storage.open();
    await storage.store(bytes);
    await storage.close();

    expect(await restoreLegacyWebCache('stored_by_4_x'), bytes);
  });

  test('without a database from 4.x, nothing is restored', () async {
    expect(await restoreLegacyWebCache('never_stored'), isNull);
  });
}
