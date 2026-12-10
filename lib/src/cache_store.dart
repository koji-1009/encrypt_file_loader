/// @docImport 'package:encrypt_file_loader/src/loader.dart';
library;

import 'dart:typed_data';

import 'package:flutter/foundation.dart' show immutable;

/// Where an [EncryptFileLoader] created with [EncryptFileLoader.withStore]
/// caches files.
///
/// The other constructors cache files in a drift database. The loader decides
/// whether a file has expired, so a store only keeps [CachedFile.expiresAt].
/// The loader doesn't close a store.
abstract interface class CacheStore {
  /// Returns the file of [key], or `null` if it isn't cached.
  Future<CachedFile?> get(String key);

  /// Caches [file] as the file of [key], replacing any file cached for it.
  Future<void> put(String key, CachedFile file);

  /// Deletes all files, and returns how many were deleted.
  Future<int> deleteAll();

  /// Deletes the files of [group], and returns how many were deleted.
  Future<int> deleteGroup(String group);

  /// Deletes the files whose [CachedFile.updated] is at or before [base], and
  /// returns how many were deleted.
  Future<int> deleteOldFiles(DateTime base);

  /// Deletes the files whose [CachedFile.expiresAt] is at or before [now], and
  /// returns how many were deleted.
  Future<int> deleteExpired(DateTime now);

  /// Reduces the space that the store takes, if it can. It may do nothing.
  Future<void> compact();
}

/// A file in a [CacheStore].
@immutable
final class CachedFile {
  const CachedFile({
    required this.bytes,
    required this.filename,
    required this.group,
    required this.updated,
    required this.expiresAt,
  });

  /// The file, encrypted as the source holds it.
  final Uint8List bytes;

  final String? filename;

  final String group;

  /// When the file was cached.
  final DateTime updated;

  /// When the file expires, or `null` if it never expires.
  final DateTime? expiresAt;
}
