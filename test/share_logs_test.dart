import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/pages/logs.dart';

void main() {
  test('a log that fits is shared as text', () {
    final logs = 'a' * maxSharedLogTextLength;
    final params = logShareParams(logs, subject: 'App logs');

    expect(params.text, logs);
    expect(params.subject, 'App logs');
    expect(params.files, isNull);
  });

  test(
    'a longer log is shared as a text file with the whole content',
    () async {
      final logs = 'ä' * (maxSharedLogTextLength + 1);
      final params = logShareParams(logs, subject: 'App logs');

      expect(params.text, isNull);
      expect(params.subject, 'App logs');
      expect(params.files, hasLength(1));
      expect(params.files!.single.mimeType, 'text/plain');
      expect(utf8.decode(await params.files!.single.readAsBytes()), logs);
      expect(params.fileNameOverrides, hasLength(1));
      expect(
        params.fileNameOverrides!.single,
        matches(RegExp(r'^obtainium-logs-[0-9T.-]+\.txt$')),
      );
    },
  );
}
