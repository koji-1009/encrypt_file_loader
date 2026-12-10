import 'package:flutter/foundation.dart';
import 'package:webcrypto/webcrypto.dart';

/// How a file is encrypted.
sealed class CryptoType {}

/// A file that isn't encrypted.
@immutable
// Only const expressions create it, and they don't run the constructor.
final class const TypePlain() implements CryptoType; // coverage:ignore-line

/// Decrypted with [AesCbcSecretKey.decryptBytes].
@immutable
final class const TypeAesCbc({
  required final AesCbcSecretKey key,
  required final Uint8List iv,
}) implements CryptoType;

/// Decrypted with [AesCtrSecretKey.decryptBytes].
@immutable
final class const TypeAesCtr({
  required final AesCtrSecretKey key,
  required final List<int> counter,
  required final int length,
}) implements CryptoType;

/// Decrypted with [AesGcmSecretKey.decryptBytes], after [authTag], if given,
/// is appended to the encrypted bytes.
@immutable
final class const TypeAesGcm({
  required final AesGcmSecretKey key,
  required final Uint8List iv,
  final List<int>? authTag,
  final List<int>? additionalData,
  final int? tagLength,
}) implements CryptoType;

/// Decrypted with [RsaOaepPrivateKey.decryptBytes].
@immutable
final class const TypeRsaOaep({
  required final RsaOaepPrivateKey key,
  final List<int>? label,
}) implements CryptoType;
