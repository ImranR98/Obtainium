import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:obtainium/services/http_range_reader.dart';
import 'package:obtainium/services/http_service.dart';
import 'package:obtainium/utils/android_binary_xml.dart';
import 'package:obtainium/utils/zip_archive_reader.dart';

const int _maxCentralDirectorySize = 16 * 1024 * 1024;
const int _maxManifestCompressedSize = 4 * 1024 * 1024;
const int _maxManifestUncompressedSize = 8 * 1024 * 1024;
const int _maxJsonCompressedSize = 1024 * 1024;
const int _maxJsonUncompressedSize = 1024 * 1024;
const int _zstdMaxWindowSize = 8 * 1024 * 1024;

class ApkVersionUnsupportedException implements Exception {
  final String reason;
  final String? fallbackPartialHash;
  final String? fallbackEtagHash;

  const ApkVersionUnsupportedException(
    this.reason, {
    this.fallbackPartialHash,
    this.fallbackEtagHash,
  });

  @override
  String toString() => 'ApkVersionUnsupportedException: $reason';
}

class ApkVersionService {
  ApkVersionService({HttpService? httpService})
    : _httpService = httpService ?? HttpService();

  final HttpService _httpService;

  Future<String> readVersion(
    String url, {
    required Map<String, dynamic> additionalSettings,
    Map<String, String>? headers,
    required bool allowVersionCode,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final reader = HttpRangeReader(
        url: url,
        additionalSettings: additionalSettings,
        headers: headers,
        httpService: _httpService,
      );
      try {
        return await _readVersion(reader, allowVersionCode);
      } on RangeProtocolException {
        if (attempt == 1) rethrow;
      } on RangeChangedException {
        if (attempt == 1) rethrow;
      } on RangeNotSupportedException catch (e) {
        throw ApkVersionUnsupportedException(
          e.reason,
          fallbackPartialHash: e.fallbackPartialHash,
          fallbackEtagHash: e.fallbackEtagHash,
        );
      } on ZipFormatException {
        throw const ApkVersionUnsupportedException('malformedArchive');
      } on BinaryXmlFormatException {
        throw const ApkVersionUnsupportedException('malformedManifest');
      }
    }
    throw const ApkVersionUnsupportedException('malformedArchive');
  }

  Future<String> _readVersion(
    HttpRangeReader reader,
    bool allowVersionCode,
  ) async {
    final total = await reader.totalLength();
    final entries = await _readDirectory(reader, 0, total);
    final manifest = _findEntry(entries, 'androidmanifest.xml');
    if (manifest != null) {
      final info = await _readManifestInfo(reader, manifest);
      return _resolve(info, allowVersionCode);
    }

    final xapk = await _readXapkManifest(reader, entries);
    if (xapk?.versionName != null) {
      return xapk!.versionName!;
    }

    final base = _selectBaseApk(entries, xapk?.baseFile);
    if (base == null) {
      throw const ApkVersionUnsupportedException('notAnApk');
    }
    if (base.isEncrypted ||
        base.compressionMethod != 0 ||
        base.compressedSize <= 0 ||
        base.compressedSize != base.uncompressedSize) {
      if (allowVersionCode && xapk?.versionCode != null) {
        return xapk!.versionCode.toString();
      }
      throw const ApkVersionUnsupportedException('compressedBundle');
    }
    try {
      final header = await _readLocalHeader(reader, base);
      final dataStart = zipLocalFileDataOffset(header, base.localHeaderOffset);
      final innerEnd = dataStart + base.compressedSize;
      if (dataStart <= 0 || innerEnd > total || innerEnd <= dataStart) {
        throw const ApkVersionUnsupportedException('malformedArchive');
      }
      final innerEntries = await _readDirectory(reader, dataStart, innerEnd);
      final innerManifest = _findEntry(innerEntries, 'androidmanifest.xml');
      if (innerManifest == null) {
        throw const ApkVersionUnsupportedException('notAnApk');
      }
      final info = await _readManifestInfo(reader, innerManifest);
      return _resolve(info, allowVersionCode);
    } on ApkVersionUnsupportedException {
      if (allowVersionCode && xapk?.versionCode != null) {
        return xapk!.versionCode.toString();
      }
      rethrow;
    }
  }

  Future<List<ZipCentralDirectoryEntry>> _readDirectory(
    HttpRangeReader reader,
    int archiveStart,
    int archiveEnd,
  ) async {
    final length = archiveEnd - archiveStart;
    if (length < 22) {
      throw const ZipFormatException('archive is too small');
    }
    final tailLength = min(65557, length);
    final tailStart = archiveEnd - tailLength;
    final tail = await reader.read(tailStart, archiveEnd - 1);
    final eocd = parseZipEndOfCentralDirectory(
      tail,
      tailStart: tailStart,
      archiveStart: archiveStart,
      archiveEnd: archiveEnd,
    );
    if (eocd.centralDirectorySize > _maxCentralDirectorySize) {
      throw const ApkVersionUnsupportedException('unsupportedZip');
    }
    if (eocd.centralDirectorySize == 0) return [];
    final centralDirectory = await reader.read(
      eocd.centralDirectoryOffset,
      eocd.centralDirectoryOffset + eocd.centralDirectorySize - 1,
    );
    return parseZipCentralDirectory(
      centralDirectory,
      archiveStart: archiveStart,
      archivePrefix: eocd.archivePrefix,
    );
  }

  ZipCentralDirectoryEntry? _findEntry(
    List<ZipCentralDirectoryEntry> entries,
    String lowerCaseName,
  ) {
    for (final entry in entries) {
      if (!entry.isDirectory && entry.name.toLowerCase() == lowerCaseName) {
        return entry;
      }
    }
    return null;
  }

  Future<AndroidManifestInfo> _readManifestInfo(
    HttpRangeReader reader,
    ZipCentralDirectoryEntry entry,
  ) async {
    final bytes = await _readEntryBytes(
      reader,
      entry,
      maxCompressedSize: _maxManifestCompressedSize,
      maxUncompressedSize: _maxManifestUncompressedSize,
    );
    return parseAndroidManifest(bytes);
  }

  Future<Uint8List> _readLocalHeader(
    HttpRangeReader reader,
    ZipCentralDirectoryEntry entry,
  ) async {
    final total = reader.totalLengthOrNull;
    if (total != null &&
        (entry.localHeaderOffset < 0 || entry.localHeaderOffset + 30 > total)) {
      throw const ZipFormatException('local header is out of bounds');
    }
    return reader.read(entry.localHeaderOffset, entry.localHeaderOffset + 29);
  }

  Future<Uint8List> _readEntryBytes(
    HttpRangeReader reader,
    ZipCentralDirectoryEntry entry, {
    required int maxCompressedSize,
    required int maxUncompressedSize,
  }) async {
    if (entry.isEncrypted || entry.compressedSize <= 0) {
      throw const ApkVersionUnsupportedException('malformedArchive');
    }
    if (entry.compressedSize > maxCompressedSize ||
        entry.uncompressedSize > maxUncompressedSize) {
      throw const ApkVersionUnsupportedException('malformedArchive');
    }
    final header = await _readLocalHeader(reader, entry);
    final dataStart = zipLocalFileDataOffset(header, entry.localHeaderOffset);
    final dataEnd = dataStart + entry.compressedSize - 1;
    final compressed = await reader.read(dataStart, dataEnd);
    return _decompressEntry(
      entry,
      compressed,
      maxUncompressedSize: maxUncompressedSize,
    );
  }

  Uint8List _decompressEntry(
    ZipCentralDirectoryEntry entry,
    Uint8List compressed, {
    required int maxUncompressedSize,
  }) {
    try {
      switch (entry.compressionMethod) {
        case 0:
          if (compressed.length > maxUncompressedSize ||
              (entry.uncompressedSize > 0 &&
                  compressed.length != entry.uncompressedSize)) {
            throw const ApkVersionUnsupportedException('malformedArchive');
          }
          return compressed;
        case 8:
          return const ZLibDecoder().decodeBytes(
            compressed,
            raw: true,
            throwOnError: true,
            maxOutputSize: maxUncompressedSize,
          );
        case 93:
          return ZstdDecoder(maxWindowSize: _zstdMaxWindowSize).decodeBytes(
            compressed,
            throwOnError: true,
            maxOutputSize: maxUncompressedSize,
          );
        default:
          throw const ApkVersionUnsupportedException('malformedArchive');
      }
    } on ApkVersionUnsupportedException {
      rethrow;
    } catch (_) {
      throw const ApkVersionUnsupportedException('malformedManifest');
    }
  }

  Future<_XapkManifestData?> _readXapkManifest(
    HttpRangeReader reader,
    List<ZipCentralDirectoryEntry> entries,
  ) async {
    var entry = _findEntry(entries, 'manifest.json');
    if (entry == null) {
      for (final candidate in entries) {
        if (!candidate.isDirectory &&
            candidate.name.toLowerCase().endsWith('/manifest.json')) {
          entry = candidate;
          break;
        }
      }
    }
    if (entry == null) return null;
    try {
      final bytes = await _readEntryBytes(
        reader,
        entry,
        maxCompressedSize: _maxJsonCompressedSize,
        maxUncompressedSize: _maxJsonUncompressedSize,
      );
      final decoded = jsonDecode(utf8.decode(bytes, allowMalformed: true));
      if (decoded is! Map) return null;
      final versionName = _firstString(decoded, const [
        'version_name',
        'versionName',
      ]);
      final versionCode = _firstInt(decoded, const [
        'version_code',
        'versionCode',
      ]);
      return _XapkManifestData(
        versionName: versionName,
        versionCode: versionCode,
        baseFile: _baseFileFromSplitApks(decoded),
      );
    } on ApkVersionUnsupportedException {
      return null;
    } on FormatException {
      return null;
    }
  }

  String? _firstString(Map<dynamic, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key]?.toString().trim();
      if (value != null && value.isNotEmpty) return value;
    }
    return null;
  }

  int? _firstInt(Map<dynamic, dynamic> json, List<String> keys) {
    for (final key in keys) {
      final value = json[key];
      if (value is int) return value;
      if (value is num) return value.toInt();
      final parsed = int.tryParse(value?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return null;
  }

  String? _baseFileFromSplitApks(Map<dynamic, dynamic> json) {
    final splits = json['split_apks'];
    if (splits is! List) return null;
    for (final split in splits) {
      if (split is! Map) continue;
      final id = split['id']?.toString().toLowerCase();
      final file = split['file']?.toString().replaceAll('\\', '/');
      if (file == null || file.isEmpty) continue;
      if (id == 'base' ||
          file.toLowerCase().endsWith('/base.apk') ||
          file.toLowerCase() == 'base.apk') {
        return file;
      }
    }
    return null;
  }

  ZipCentralDirectoryEntry? _selectBaseApk(
    List<ZipCentralDirectoryEntry> entries,
    String? preferredFile,
  ) {
    final apks = entries
        .where(
          (e) =>
              !e.isDirectory &&
              e.name.toLowerCase().endsWith('.apk') &&
              !e.isEncrypted,
        )
        .toList();
    if (preferredFile != null) {
      final preferredLower = preferredFile.toLowerCase().replaceAll('\\', '/');
      for (final entry in apks) {
        if (entry.name.toLowerCase() == preferredLower) return entry;
      }
    }
    if (apks.isEmpty) return null;
    if (apks.length == 1) return apks.single;
    final scored =
        apks.map((entry) => MapEntry(_baseApkScore(entry.name), entry)).toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    final bestScore = scored.first.key;
    final best = scored.where((entry) => entry.key == bestScore).toList();
    if (bestScore >= 5 && best.length > 1) return null;
    return best.first.value;
  }

  int _baseApkScore(String name) {
    final lower = name.toLowerCase();
    if (lower == 'universal.apk' || lower.endsWith('/universal.apk')) return 0;
    if (lower == 'base.apk' || lower.endsWith('/base.apk')) return 1;
    if (lower.endsWith('/base-master.apk') || lower == 'base-master.apk') {
      return 2;
    }
    if (RegExp(r'(^|/)base-master[^/]*\.apk$').hasMatch(lower)) return 3;
    if (RegExp(r'(^|/)base[^/]*\.apk$').hasMatch(lower)) return 4;
    if (!lower.contains('config.') &&
        !lower.contains('split_config') &&
        !lower.contains('/config')) {
      return 5;
    }
    return 6;
  }

  String _resolve(AndroidManifestInfo info, bool allowVersionCode) {
    if (allowVersionCode && info.versionCode != null) {
      return info.versionCode.toString();
    }
    if (info.versionName != null) return info.versionName!;
    throw ApkVersionUnsupportedException(
      info.versionNameIsReference ? 'resourceReference' : 'noVersion',
    );
  }
}

class _XapkManifestData {
  final String? versionName;
  final int? versionCode;
  final String? baseFile;

  const _XapkManifestData({this.versionName, this.versionCode, this.baseFile});
}
