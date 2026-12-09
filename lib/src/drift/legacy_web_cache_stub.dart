import 'dart:typed_data';

/// The database that 4.x stored in IndexedDB under [name]: always `null`
/// outside the web.
Future<Uint8List?> restoreLegacyWebCache(String name) async => null;
