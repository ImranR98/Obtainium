import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/utils/zip_archive_reader.dart';

import 'support/apk_fixtures.dart';

void main() {
  List<ZipCentralDirectoryEntry> readEntries(
    Uint8List archiveBytes, {
    int archiveStart = 0,
  }) {
    final archiveEnd = archiveStart + archiveBytes.length;
    final tailLength = archiveBytes.length < 65557
        ? archiveBytes.length
        : 65557;
    final tailStart = archiveEnd - tailLength;
    final tail = Uint8List.sublistView(
      archiveBytes,
      archiveBytes.length - tailLength,
    );
    final eocd = parseZipEndOfCentralDirectory(
      tail,
      tailStart: tailStart,
      archiveStart: archiveStart,
      archiveEnd: archiveEnd,
    );
    final cd = Uint8List.sublistView(
      archiveBytes,
      eocd.centralDirectoryOffset - archiveStart,
      eocd.centralDirectoryOffset - archiveStart + eocd.centralDirectorySize,
    );
    return parseZipCentralDirectory(
      cd,
      archiveStart: archiveStart,
      archivePrefix: eocd.archivePrefix,
    );
  }

  test('reads stored and deflated entries', () {
    final bytes = buildZip([
      FixtureFile('stored.txt', utf8.encode('stored'), stored: true),
      FixtureFile('deflated.txt', utf8.encode('deflated ' * 100)),
    ]);

    final entries = readEntries(bytes);

    expect(entries.map((e) => e.name), ['stored.txt', 'deflated.txt']);
    expect(entries[0].compressionMethod, 0);
    expect(entries[0].compressedSize, entries[0].uncompressedSize);
    expect(entries[1].compressionMethod, 8);
    expect(entries[1].compressedSize, lessThan(entries[1].uncompressedSize));
  });

  test('resolves local header data offsets with local extra fields', () {
    final files = [
      FixtureFile('stored.txt', utf8.encode('stored'), stored: true),
      FixtureFile('deflated.txt', utf8.encode('deflated ' * 100)),
    ];
    final bytes = buildZip(files);
    final entries = readEntries(bytes);

    for (var i = 0; i < entries.length; i++) {
      final entry = entries[i];
      final header = Uint8List.sublistView(
        bytes,
        entry.localHeaderOffset,
        entry.localHeaderOffset + 30,
      );
      final dataStart = zipLocalFileDataOffset(header, entry.localHeaderOffset);
      final data = Uint8List.sublistView(
        bytes,
        dataStart,
        dataStart + entry.compressedSize,
      );
      if (files[i].name == 'stored.txt') {
        expect(data, files[i].bytes);
      } else {
        expect(data.length, entry.compressedSize);
      }
    }
  });

  test('supports archives with a prefix', () {
    final zip = buildZip([
      FixtureFile('stored.txt', utf8.encode('stored'), stored: true),
    ]);
    const prefixLength = 100;
    final prefixed = Uint8List(prefixLength + zip.length)
      ..setAll(prefixLength, zip);
    final entries = readEntries(prefixed);

    expect(entries.single.name, 'stored.txt');
    expect(
      entries.single.localHeaderOffset,
      greaterThanOrEqualTo(prefixLength),
    );
  });

  test('rejects a truncated end of central directory', () {
    final bytes = buildZip([
      FixtureFile('stored.txt', utf8.encode('stored'), stored: true),
    ]);
    final truncated = Uint8List.sublistView(bytes, 0, bytes.length - 10);

    expect(() => readEntries(truncated), throwsA(isA<ZipFormatException>()));
  });
}
