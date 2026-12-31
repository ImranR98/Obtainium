import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:android_package_manager/android_package_manager.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/models/app.dart';

/// Identifies an APK by size and content, as `<bytes>:<SHA-256>`.
String apkFingerprint(int size, String sha256) =>
    '$size:${sha256.toLowerCase()}';

// By path, which Android changes with every install.
final Map<String, Future<String>> _hashes = {};

/// Whether the APK installed on the device is one of [app]'s latest release,
/// whatever its version is called there.
///
/// A release named `1.2.3+patches.4` installs as `1.2.3`, so an app that was
/// not installed from here (but from another Obtainium, or before it was added)
/// would be offered as an update of itself. The file is only read if its size
/// matches, and once.
Future<bool> isLatestReleaseInstalled(App app, PackageInfo? installed) async {
  final info = installed?.applicationInfo;
  final path = info?.sourceDir;
  if (app.apkFingerprints.isEmpty ||
      path == null ||
      (info?.splitSourceDirs?.isNotEmpty ?? false)) {
    return false;
  }
  return matchesApkFingerprint(path, app.apkFingerprints);
}

@visibleForTesting
Future<bool> matchesApkFingerprint(
  String path,
  List<String> fingerprints,
) async {
  try {
    final size = await File(path).length();
    if (!fingerprints.any((f) => f.startsWith('$size:'))) return false;
    final hash = await (_hashes[path] ??= Isolate.run(
      () async => '${await sha256.bind(File(path).openRead()).first}',
    ));
    return fingerprints.contains(apkFingerprint(size, hash));
  } on FileSystemException catch (e) {
    AppLogger.info('Could not read the installed APK $path: $e');
    unawaited(_hashes.remove(path) ?? Future.value());
    return false;
  }
}
