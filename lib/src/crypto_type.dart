import 'package:flutter/foundation.dart';
import 'package:webcrypto/webcrypto.dart';

/// How a file is encrypted.
sealed class CryptoType {}

/// A file that isn't encrypted.
@immutable
final class TypePlain implements CryptoType {
  // Only const expressions create it, and they don't run the constructor.
  const TypePlain(); // coverage:ignore-line
}

/// Decrypted with [AesCbcSecretKey.decryptBytes].
@immutable
final class TypeAesCbc implements CryptoType {
  const TypeAesCbc({required this.key, required this.iv});

  final AesCbcSecretKey key;
  final Uint8List iv;
}

/// Decrypted with [AesCtrSecretKey.decryptBytes].
@immutable
final class TypeAesCtr implements CryptoType {
  const TypeAesCtr({
    required this.key,
    required this.counter,
    required this.length,
  });

  final AesCtrSecretKey key;
  final List<int> counter;
  final int length;
}

/// Decrypted with [AesGcmSecretKey.decryptBytes], after [authTag], if given,
/// is appended to the encrypted bytes.
@immutable
final class TypeAesGcm implements CryptoType {
  const TypeAesGcm({
    required this.key,
    required this.iv,
    this.authTag,
    this.additionalData,
    this.tagLength,
  });

  final AesGcmSecretKey key;
  final Uint8List iv;
  final List<int>? authTag;
  final List<int>? additionalData;
  final int? tagLength;
}

/// Decrypted with [RsaOaepPrivateKey.decryptBytes].
@immutable
final class TypeRsaOaep implements CryptoType {
  const TypeRsaOaep({required this.key, this.label});

  final RsaOaepPrivateKey key;
  final List<int>? label;
}
