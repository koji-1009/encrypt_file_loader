import 'package:encrypt_file_loader/src/content_disposition.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('filename is read from a quoted string or a token', () {
    expect(
      filenameFromContentDisposition('attachment; filename="report.pdf"'),
      'report.pdf',
    );
    expect(
      filenameFromContentDisposition('attachment; filename=report.pdf'),
      'report.pdf',
    );
    expect(
      filenameFromContentDisposition('attachment;\tfilename="tab.pdf"'),
      'tab.pdf',
    );
  });

  test('parameter names are case-insensitive', () {
    expect(
      filenameFromContentDisposition('ATTACHMENT; FILENAME="a b.txt"'),
      'a b.txt',
    );
  });

  test('escapes in a quoted string are decoded', () {
    expect(
      filenameFromContentDisposition(r'attachment; filename="say \"hi\".txt"'),
      'say "hi".txt',
    );
  });

  test('filename* takes precedence over filename', () {
    expect(
      filenameFromContentDisposition(
        'attachment; filename="fallback.txt"; '
        "filename*=UTF-8''%E6%97%A5%E6%9C%AC.txt",
      ),
      '日本.txt',
    );
    expect(
      filenameFromContentDisposition(
        "attachment; filename*=UTF-8''%E6%97%A5%E6%9C%AC.txt; "
        'filename="fallback.txt"',
      ),
      '日本.txt',
    );
  });

  test('filename* in ISO-8859-1 is decoded', () {
    expect(
      filenameFromContentDisposition(
        "attachment; filename*=iso-8859-1'en'%A3%20rates.txt",
      ),
      '£ rates.txt',
    );
  });

  test('a plus sign in filename* is not a space', () {
    expect(
      filenameFromContentDisposition("attachment; filename*=UTF-8''C++.txt"),
      'C++.txt',
    );
  });

  test('an invalid filename* falls back to filename', () {
    for (final extended in [
      "UTF-8''%ZZ.txt",
      "UTF-8''%FF.txt",
      "Shift_JIS''%93%FA.txt",
      'no-quotes.txt',
    ]) {
      expect(
        filenameFromContentDisposition(
          'attachment; filename*=$extended; filename="ok.txt"',
        ),
        'ok.txt',
        reason: extended,
      );
    }
  });

  test('only the last component of a path is used', () {
    expect(
      filenameFromContentDisposition('attachment; filename="../../etc/passwd"'),
      'passwd',
    );
    expect(
      filenameFromContentDisposition(
        r'attachment; filename="C:\\dir\\file.txt"',
      ),
      'file.txt',
    );
  });

  test('the names . and .. give null, and filename* falls back to '
      'filename', () {
    for (final filename in ['.', '..', '../..']) {
      expect(
        filenameFromContentDisposition('attachment; filename="$filename"'),
        isNull,
        reason: filename,
      );
    }
    expect(
      filenameFromContentDisposition(
        "attachment; filename*=UTF-8''..; "
        'filename="ok.txt"',
      ),
      'ok.txt',
    );
  });

  test('a header without a file name gives null', () {
    expect(filenameFromContentDisposition('inline'), isNull);
    expect(filenameFromContentDisposition('attachment; filename=""'), isNull);
    expect(
      filenameFromContentDisposition('attachment; filename="dir/"'),
      isNull,
    );
  });

  test('a malformed header gives null', () {
    expect(
      filenameFromContentDisposition('attachment; filename="unterminated'),
      isNull,
    );
  });
}
