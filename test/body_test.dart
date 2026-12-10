import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt_file_loader/src/body.dart';
import 'package:encrypt_file_loader/src/response_type.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bodyBytes bytes are the file', () {
    final body = Uint8List.fromList([1, 2, 3]);

    expect(fileFromBody(ResponseType.bodyBytes, body), same(body));
  });

  test('bodyText bytes from 0 to 255, written like 1 or 1.0, are the '
      'file', () {
    for (final body in ['[0, 1, 255]', '[0.0, 1e0, 2.55e2]']) {
      expect(fileFromBody(ResponseType.bodyText, utf8.encode(body)), [
        0,
        1,
        255,
      ], reason: body);
    }
  });

  test('bodyText bytes that are not an array of bytes are a '
      'FormatException', () {
    final bodies = {
      for (final text in [
        'not json',
        '{"bytes": [1, 2]}',
        '["1"]',
        '[1.5]',
        '[256]',
        '[-1]',
        '[1, null]',
      ])
        text: utf8.encode(text),
      'not UTF-8': Uint8List.fromList([0x5B, 0xFF, 0x5D]),
    };
    for (final MapEntry(key: name, value: body) in bodies.entries) {
      expect(
        () => fileFromBody(ResponseType.bodyText, body),
        throwsFormatException,
        reason: name,
      );
    }
  });
}
