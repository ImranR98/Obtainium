import 'dart:math';

import 'package:archive/archive_io.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/utils/android_binary_xml.dart';

const int _maxManifestSize = 8 * 1024 * 1024;

Future<int?> readApkMinSdkVersion(String apkPath) async {
  InputFileStream? input;
  try {
    input = InputFileStream(apkPath);
    final manifest = ZipDecoder()
        .decodeStream(input)
        .findFile('AndroidManifest.xml');
    if (manifest == null || manifest.size > _maxManifestSize) return null;
    final bytes = manifest.readBytes();
    return bytes == null ? null : parseMinSdkVersion(bytes);
  } catch (e) {
    AppLogger.warn('Failed to read the minimum SDK version of $apkPath: $e');
    return null;
  } finally {
    await input?.close();
  }
}

Future<AndroidTooOldError?> findAndroidTooOldError(
  Iterable<String> apkPaths,
  int deviceSdk,
) async {
  final minSdkVersions = [
    for (final path in apkPaths) ?await readApkMinSdkVersion(path),
  ];
  if (minSdkVersions.isEmpty) return null;
  final requiredSdk = minSdkVersions.reduce(min);
  return requiredSdk > deviceSdk
      ? AndroidTooOldError(requiredSdk, deviceSdk)
      : null;
}
