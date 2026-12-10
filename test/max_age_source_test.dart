import 'dart:typed_data';

import 'package:encrypt_file_loader/encrypt_file_loader.dart';
import 'package:encrypt_file_loader/src/clock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final fixed = DateTime.utc(2026, 12, 10, 12);

  setUp(() {
    clock = () => fixed;
  });

  tearDown(() {
    clock = DateTime.now;
  });

  test('a fetched file expires maxAge after it was fetched, whatever its '
      'source says', () async {
    final source = MaxAgeSource(
      _Fixed(
        SourceFile(
          bytes: Uint8List.fromList([1, 2]),
          filename: 'file.bin',
          expiresAt: fixed.add(const Duration(days: 1)),
        ),
      ),
      const Duration(minutes: 5),
    );

    final file = await source.fetch('key');

    expect(file.bytes, [1, 2]);
    expect(file.filename, 'file.bin');
    expect(file.expiresAt, fixed.add(const Duration(minutes: 5)));
  });

  test('sources with equal sources and the same maxAge are equal', () {
    final inner = _Fixed(SourceFile(bytes: Uint8List(0)));
    const minute = Duration(minutes: 1);

    expect(MaxAgeSource(inner, minute), MaxAgeSource(inner, minute));
    expect(
      MaxAgeSource(inner, minute).hashCode,
      MaxAgeSource(inner, minute).hashCode,
    );
    expect(
      MaxAgeSource(inner, minute),
      isNot(MaxAgeSource(inner, const Duration(minutes: 2))),
    );
    expect(
      MaxAgeSource(inner, minute),
      isNot(MaxAgeSource(_Fixed(SourceFile(bytes: Uint8List(0))), minute)),
    );
  });
}

class _Fixed implements FileSource {
  _Fixed(this._file);

  final SourceFile _file;

  @override
  Future<SourceFile> fetch(String key) async => _file;
}
