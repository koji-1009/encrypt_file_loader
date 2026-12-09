import 'dart:typed_data';

// DriftWebStorage is deprecated, but it is the only API that reads the
// storage that 4.x wrote.
// ignore: deprecated_member_use
import 'package:drift/web.dart' show DriftWebStorage;

/// The database that 4.x stored in IndexedDB under [name], or `null` if there
/// is none or it can't be read.
///
/// 5.0.0 imported it the same way when it created its database, so that the
/// files that 4.x cached aren't downloaded again.
Future<Uint8List?> restoreLegacyWebCache(String name) async {
  try {
    final storage = await DriftWebStorage.indexedDbIfSupported(name);
    await storage.open();
    try {
      return await storage.restore();
    } finally {
      await storage.close();
    }
  } on Object {
    // A cache that can't be read is downloaded again, as if there were none.
    return null;
  }
}
