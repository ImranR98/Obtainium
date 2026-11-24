import 'dart:convert';
import 'dart:typed_data';

const int zipEndOfCentralDirectorySignature = 0x06054b50;
const int zipCentralDirectoryEntrySignature = 0x02014b50;
const int zipLocalFileHeaderSignature = 0x04034b50;

class ZipFormatException implements Exception {
  final String message;

  const ZipFormatException(this.message);

  @override
  String toString() => 'ZipFormatException: $message';
}

class ZipEndOfCentralDirectory {
  final int eocdOffset;
  final int centralDirectoryOffset;
  final int centralDirectorySize;
  final int entryCount;
  final int archivePrefix;

  const ZipEndOfCentralDirectory({
    required this.eocdOffset,
    required this.centralDirectoryOffset,
    required this.centralDirectorySize,
    required this.entryCount,
    required this.archivePrefix,
  });
}

class ZipCentralDirectoryEntry {
  final String name;
  final int compressionMethod;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
  final int generalPurposeFlags;
  final int crc32;

  const ZipCentralDirectoryEntry({
    required this.name,
    required this.compressionMethod,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
    required this.generalPurposeFlags,
    required this.crc32,
  });

  bool get isEncrypted => generalPurposeFlags & 1 != 0;

  bool get isDirectory => name.endsWith('/');
}

ZipEndOfCentralDirectory parseZipEndOfCentralDirectory(
  Uint8List tail, {
  required int tailStart,
  required int archiveStart,
  required int archiveEnd,
}) {
  final eocdIndex = _findEndOfCentralDirectory(tail);
  if (eocdIndex < 0) {
    throw const ZipFormatException('end of central directory not found');
  }
  final data = ByteData.sublistView(tail);
  final diskNumber = data.getUint16(eocdIndex + 4, Endian.little);
  final centralDirectoryDisk = data.getUint16(eocdIndex + 6, Endian.little);
  final entriesOnDisk = data.getUint16(eocdIndex + 8, Endian.little);
  final totalEntries = data.getUint16(eocdIndex + 10, Endian.little);
  final centralDirectorySize = data.getUint32(eocdIndex + 12, Endian.little);
  final centralDirectoryOffset = data.getUint32(eocdIndex + 16, Endian.little);
  final commentLength = data.getUint16(eocdIndex + 20, Endian.little);
  final eocdOffset = tailStart + eocdIndex;

  if (diskNumber != 0 || centralDirectoryDisk != 0) {
    throw const ZipFormatException('multi-disk archives are not supported');
  }
  if (entriesOnDisk != totalEntries) {
    throw const ZipFormatException('central directory entry count mismatch');
  }
  if (centralDirectorySize == 0xffffffff ||
      centralDirectoryOffset == 0xffffffff ||
      totalEntries == 0xffff) {
    throw const ZipFormatException('zip64 archives are not supported');
  }
  if (eocdIndex + 22 + commentLength != tail.length) {
    throw const ZipFormatException('central directory comment is truncated');
  }

  final absoluteCentralDirectoryOffset = archiveStart + centralDirectoryOffset;
  final expectedCentralDirectoryOffset = eocdOffset - centralDirectorySize;
  var archivePrefix = 0;
  if (expectedCentralDirectoryOffset >= archiveStart &&
      expectedCentralDirectoryOffset >= absoluteCentralDirectoryOffset) {
    archivePrefix =
        expectedCentralDirectoryOffset - absoluteCentralDirectoryOffset;
  }
  final centralDirectoryStart = absoluteCentralDirectoryOffset + archivePrefix;
  if (centralDirectoryStart < archiveStart ||
      centralDirectoryStart + centralDirectorySize > eocdOffset ||
      centralDirectoryStart + centralDirectorySize > archiveEnd) {
    throw const ZipFormatException('central directory is out of bounds');
  }

  return ZipEndOfCentralDirectory(
    eocdOffset: eocdOffset,
    centralDirectoryOffset: centralDirectoryStart,
    centralDirectorySize: centralDirectorySize,
    entryCount: totalEntries,
    archivePrefix: archivePrefix,
  );
}

int _findEndOfCentralDirectory(Uint8List tail) {
  final data = ByteData.sublistView(tail);
  int? fallback;
  for (var index = tail.length - 22; index >= 0; index--) {
    if (data.getUint32(index, Endian.little) !=
        zipEndOfCentralDirectorySignature) {
      continue;
    }
    fallback ??= index;
    final commentLength = data.getUint16(index + 20, Endian.little);
    if (index + 22 + commentLength == tail.length) {
      return index;
    }
  }
  return fallback ?? -1;
}

List<ZipCentralDirectoryEntry> parseZipCentralDirectory(
  Uint8List bytes, {
  required int archiveStart,
  required int archivePrefix,
  int maxEntries = 100000,
}) {
  final data = ByteData.sublistView(bytes);
  final entries = <ZipCentralDirectoryEntry>[];
  var offset = 0;
  while (offset + 46 <= bytes.length) {
    if (data.getUint32(offset, Endian.little) !=
        zipCentralDirectoryEntrySignature) {
      throw const ZipFormatException('invalid central directory entry');
    }
    final flags = data.getUint16(offset + 8, Endian.little);
    final compressionMethod = data.getUint16(offset + 10, Endian.little);
    final crc32 = data.getUint32(offset + 16, Endian.little);
    var compressedSize = data.getUint32(offset + 20, Endian.little);
    var uncompressedSize = data.getUint32(offset + 24, Endian.little);
    final nameLength = data.getUint16(offset + 28, Endian.little);
    final extraLength = data.getUint16(offset + 30, Endian.little);
    final commentLength = data.getUint16(offset + 32, Endian.little);
    var localHeaderOffset = data.getUint32(offset + 42, Endian.little);
    final entryEnd = offset + 46 + nameLength + extraLength + commentLength;
    if (entryEnd > bytes.length) {
      throw const ZipFormatException('central directory entry is truncated');
    }
    final nameBytes = bytes.sublist(offset + 46, offset + 46 + nameLength);
    final name = utf8
        .decode(nameBytes, allowMalformed: true)
        .replaceAll('\\', '/');
    final extraStart = offset + 46 + nameLength;
    final extraEnd = extraStart + extraLength;
    if (compressedSize == 0xffffffff ||
        uncompressedSize == 0xffffffff ||
        localHeaderOffset == 0xffffffff) {
      final zip64 = _readZip64Extra(
        data,
        extraStart,
        extraEnd,
        readUncompressed: uncompressedSize == 0xffffffff,
        readCompressed: compressedSize == 0xffffffff,
        readOffset: localHeaderOffset == 0xffffffff,
      );
      compressedSize = zip64.compressedSize ?? compressedSize;
      uncompressedSize = zip64.uncompressedSize ?? uncompressedSize;
      localHeaderOffset = zip64.localHeaderOffset ?? localHeaderOffset;
    }
    entries.add(
      ZipCentralDirectoryEntry(
        name: name,
        compressionMethod: compressionMethod,
        compressedSize: compressedSize,
        uncompressedSize: uncompressedSize,
        localHeaderOffset: archiveStart + archivePrefix + localHeaderOffset,
        generalPurposeFlags: flags,
        crc32: crc32,
      ),
    );
    if (entries.length > maxEntries) {
      throw const ZipFormatException('too many central directory entries');
    }
    offset = entryEnd;
  }
  return entries;
}

({int? uncompressedSize, int? compressedSize, int? localHeaderOffset})
_readZip64Extra(
  ByteData data,
  int start,
  int end, {
  required bool readUncompressed,
  required bool readCompressed,
  required bool readOffset,
}) {
  var offset = start;
  while (offset + 4 <= end) {
    final id = data.getUint16(offset, Endian.little);
    final size = data.getUint16(offset + 2, Endian.little);
    final valueStart = offset + 4;
    final valueEnd = valueStart + size;
    if (valueEnd > end) {
      throw const ZipFormatException('invalid ZIP extra field');
    }
    if (id == 1) {
      var valueOffset = valueStart;
      int? uncompressedSize;
      int? compressedSize;
      int? localHeaderOffset;
      if (readUncompressed && valueOffset + 8 <= valueEnd) {
        uncompressedSize = data.getUint64(valueOffset, Endian.little);
        valueOffset += 8;
      }
      if (readCompressed && valueOffset + 8 <= valueEnd) {
        compressedSize = data.getUint64(valueOffset, Endian.little);
        valueOffset += 8;
      }
      if (readOffset && valueOffset + 8 <= valueEnd) {
        localHeaderOffset = data.getUint64(valueOffset, Endian.little);
      }
      return (
        uncompressedSize: uncompressedSize,
        compressedSize: compressedSize,
        localHeaderOffset: localHeaderOffset,
      );
    }
    offset = valueEnd;
  }
  throw const ZipFormatException('ZIP64 extra field is missing');
}

int zipLocalFileDataOffset(Uint8List header, int localHeaderOffset) {
  if (header.length < 30) {
    throw const ZipFormatException('local header is truncated');
  }
  final data = ByteData.sublistView(header);
  if (data.getUint32(0, Endian.little) != zipLocalFileHeaderSignature) {
    throw const ZipFormatException('invalid local header');
  }
  final nameLength = data.getUint16(26, Endian.little);
  final extraLength = data.getUint16(28, Endian.little);
  return localHeaderOffset + 30 + nameLength + extraLength;
}
