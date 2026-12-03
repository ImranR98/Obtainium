import 'dart:async';

import 'package:app_archiving/app_archiving.dart';
import 'package:flutter/services.dart';
import 'package:obtainium/core/logging/app_logger.dart';

enum UnarchivalStatus {
  ok(0),
  insufficientStorage(2),
  noConnectivity(3),
  genericError(100);

  final int code;
  const UnarchivalStatus(this.code);
}

class UnarchiveRequest {
  final String packageName;
  final int unarchiveId;
  final bool allUsers;

  const UnarchiveRequest({
    required this.packageName,
    required this.unarchiveId,
    this.allUsers = false,
  });

  static UnarchiveRequest? fromNative(Object? raw) {
    if (raw is! Map) return null;
    final packageName = raw['packageName'];
    final unarchiveId = raw['unarchiveId'];
    if (packageName is! String || packageName.isEmpty || unarchiveId is! int) {
      return null;
    }
    return UnarchiveRequest(
      packageName: packageName,
      unarchiveId: unarchiveId,
      allUsers: raw['allUsers'] == true,
    );
  }
}

class ArchivingStatusResult {
  final int status;
  final String? message;

  const ArchivingStatusResult(this.status, this.message);

  bool get isSuccess => status == 0;

  static ArchivingStatusResult fromNative(Object? raw) {
    if (raw is! Map) return const ArchivingStatusResult(1, null);
    final status = raw['status'];
    final message = raw['message'];
    return ArchivingStatusResult(
      status is int ? status : 1,
      message is String ? message : null,
    );
  }
}

class ArchiveBridge {
  ArchiveBridge._();

  static final ArchiveBridge instance = ArchiveBridge._();

  static const MethodChannel _channel = MethodChannel(appArchivingChannelName);

  bool? _supported;

  Future<bool> isSupported() async {
    if (_supported != null) return _supported!;
    try {
      _supported = await _channel.invokeMethod<bool>('isSupported') ?? false;
    } catch (e) {
      AppLogger.warn('App archiving support check failed: $e');
      _supported = false;
    }
    return _supported!;
  }

  Future<Set<String>> archivedPackages() async {
    if (!await isSupported()) return const {};
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'archivedPackages',
      );
      return {...?raw?.whereType<String>()};
    } catch (e) {
      AppLogger.warn('Could not list archived packages: $e');
      return const {};
    }
  }

  Future<bool> isArchived(String packageName) async =>
      (await archivedPackages()).contains(packageName);

  Future<bool> canArchive(String packageName) async {
    if (!await isSupported()) return false;
    try {
      return await _channel.invokeMethod<bool>('canArchive', {
            'packageName': packageName,
          }) ??
          false;
    } catch (e) {
      AppLogger.warn(
        'Could not check whether $packageName can be archived: $e',
      );
      return false;
    }
  }

  Future<ArchivingStatusResult> requestArchive(String packageName) async {
    return ArchivingStatusResult.fromNative(
      await _channel.invokeMethod('requestArchive', {
        'packageName': packageName,
      }),
    );
  }

  Future<ArchivingStatusResult> requestUnarchive(String packageName) async {
    return ArchivingStatusResult.fromNative(
      await _channel.invokeMethod('requestUnarchive', {
        'packageName': packageName,
      }),
    );
  }

  Future<UnarchiveRequest?> nextUnarchiveRequest() async =>
      UnarchiveRequest.fromNative(
        await _channel.invokeMethod('nextUnarchiveRequest'),
      );

  Future<bool> reportUnarchivalStatus(
    int unarchiveId,
    UnarchivalStatus status, {
    int requiredBytes = 0,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('reportUnarchivalStatus', {
            'unarchiveId': unarchiveId,
            'status': status.code,
            'requiredBytes': requiredBytes,
          }) ??
          false;
    } catch (e) {
      AppLogger.warn('Could not report unarchival status ${status.name}: $e');
      return false;
    }
  }

  Future<bool> beginUnarchiveSession(
    UnarchiveRequest request, {
    int expectedBytes = 0,
  }) async {
    final raw = await _channel.invokeMethod('beginUnarchiveSession', {
      'packageName': request.packageName,
      'unarchiveId': request.unarchiveId,
      'expectedBytes': expectedBytes,
    });
    return raw is Map && raw['started'] == true;
  }

  Future<void> setUnarchiveProgress(
    String packageName, {
    double? progress,
    String? text,
  }) async {
    try {
      await _channel.invokeMethod('setUnarchiveProgress', {
        'packageName': packageName,
        'progress': progress,
        'text': text,
      });
    } catch (e) {
      AppLogger.warn('Could not update unarchive progress: $e');
    }
  }

  Future<ArchivingStatusResult> installUnarchiveSession(
    String packageName,
    List<String> apkPaths,
  ) async {
    return ArchivingStatusResult.fromNative(
      await _channel.invokeMethod('installUnarchiveSession', {
        'packageName': packageName,
        'apkPaths': apkPaths,
      }),
    );
  }

  Future<void> abandonUnarchiveSession(String packageName) async {
    try {
      await _channel.invokeMethod('abandonUnarchiveSession', {
        'packageName': packageName,
      });
    } catch (e) {
      AppLogger.warn('Could not abandon unarchive session: $e');
    }
  }
}
