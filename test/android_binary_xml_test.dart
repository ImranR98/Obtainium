import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/utils/android_binary_xml.dart';

import 'support/apk_fixtures.dart';

void main() {
  test('parses a UTF-8 manifest', () {
    final info = parseAndroidManifest(
      buildManifestXml(
        versionName: '1.2.3-π',
        versionCode: 123,
        packageName: 'com.example.utf8',
      ),
    );

    expect(info.packageName, 'com.example.utf8');
    expect(info.versionCode, 123);
    expect(info.versionName, '1.2.3-π');
    expect(info.versionNameIsReference, isFalse);
  });

  test('parses a UTF-16 manifest', () {
    final info = parseAndroidManifest(
      buildManifestXml(
        versionName: '2.0.0-beta',
        versionCode: 200,
        packageName: 'com.example.utf16',
        utf8Strings: false,
      ),
    );

    expect(info.packageName, 'com.example.utf16');
    expect(info.versionCode, 200);
    expect(info.versionName, '2.0.0-beta');
  });

  test('handles long UTF-8 strings', () {
    final longName = '1.0.0-${'a' * 200}';
    final info = parseAndroidManifest(
      buildManifestXml(versionName: longName, utf8Strings: true),
    );

    expect(info.versionName, longName);
  });

  test('reads both UTF-16 char length and UTF-8 byte length prefixes', () {
    final manifest = buildManifestXml(
      versionName: '1.2.3-π',
      versionCode: 123,
      packageName: 'com.example.utf8',
      utf8Strings: true,
    );
    const piBytes = [7, 8, 0x31, 0x2e, 0x32, 0x2e, 0x33, 0x2d, 0xcf, 0x80, 0];
    final hasTwoPrefixEntry = Iterable.generate(
      manifest.length - piBytes.length + 1,
      (i) => manifest.sublist(i, i + piBytes.length),
    ).any((slice) => listEquals(slice, piBytes));
    expect(hasTwoPrefixEntry, isTrue);

    final info = parseAndroidManifest(manifest);
    expect(info.versionName, '1.2.3-π');
  });

  test('marks a resource-referenced version name', () {
    final info = parseAndroidManifest(
      buildManifestXml(
        versionName: 'ignored',
        versionNameIsReference: true,
        versionCode: 42,
      ),
    );

    expect(info.versionName, isNull);
    expect(info.versionNameIsReference, isTrue);
    expect(info.versionCode, 42);
  });

  test('supports a manifest without versionName', () {
    final info = parseAndroidManifest(
      buildManifestXml(versionName: null, versionCode: 7),
    );

    expect(info.versionName, isNull);
    expect(info.versionNameIsReference, isFalse);
    expect(info.versionCode, 7);
  });

  test('reads versionCodeMajor when present', () {
    final info = parseAndroidManifest(
      buildManifestXml(versionCode: 1, versionCodeMajor: 2),
    );

    expect(info.versionCode, 1);
    expect(info.versionCodeMajor, 2);
  });

  test('rejects malformed chunks', () {
    expect(
      () => parseAndroidManifest(buildManifestXml().sublist(0, 12)),
      throwsA(isA<BinaryXmlFormatException>()),
    );
  });
}
