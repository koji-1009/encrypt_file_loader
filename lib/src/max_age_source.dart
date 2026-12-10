import 'package:encrypt_file_loader/src/clock.dart';
import 'package:encrypt_file_loader/src/source.dart';
import 'package:flutter/foundation.dart' show immutable;

/// A [FileSource] that fetches files from [source], and makes each expire
/// [maxAge] after it was fetched, whatever expiry [source] gives it.
///
/// Sources with equal [source]s and the same [maxAge] are equal.
@immutable
final class MaxAgeSource implements FileSource {
  const MaxAgeSource(this.source, this.maxAge);

  final FileSource source;

  final Duration maxAge;

  @override
  Future<SourceFile> fetch(String key) async {
    final file = await source.fetch(key);
    return SourceFile(
      bytes: file.bytes,
      filename: file.filename,
      expiresAt: now().add(maxAge),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MaxAgeSource && other.source == source && other.maxAge == maxAge;

  @override
  int get hashCode => Object.hash(source, maxAge);
}
