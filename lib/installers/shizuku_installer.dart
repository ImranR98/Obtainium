import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/installer.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:shizuku_apk_installer/shizuku_apk_installer.dart';

/// How many times to re-check a transiently unavailable Shizuku/Dhizuku binder
/// before reporting that the service is not running.
const int _permissionCheckAttempts = 4;

/// Delay between transient binder availability checks.
const Duration _permissionCheckRetryDelay = Duration(milliseconds: 500);

/// Installs via the Shizuku/Dhizuku/Sui binder API for elevated installs with
/// no user-facing permission dialog. Supports silent installs.
class ShizukuInstaller extends Installer {
  ShizukuInstaller(super.settingsProvider);

  /// Maps the `shizukuInstallerMode` setting to the plugin's backend mode.
  static InstallerMode modeForSetting(String setting) => switch (setting) {
    'shizuku' => InstallerMode.shizuku,
    'dhizuku' => InstallerMode.dhizuku,
    _ => InstallerMode.auto,
  };

  /// How long the next call waits for the plugin to finish the running one. A
  /// result that never arrives (#3369) must not block the calls after it.
  @visibleForTesting
  static Duration pluginBusyTimeout = const Duration(seconds: 30);

  /// Completes once the last queued call has started.
  static Future<void> _lastStarted = Future.value();

  /// Completes once the last started call has finished.
  static Future<void> _lastFinished = Future.value();

  /// Runs [call] once the plugin is done with the calls before it.
  ///
  /// The plugin handles one call at a time: a call that arrives during another
  /// cancels that one and fails itself. Installs do overlap: the package is
  /// visible, and the next install starts, before Android reports the result
  /// of the previous one (#3369). [call] must begin with [_setMode].
  static Future<T> _whenPluginIdle<T>(Future<T> Function() call) async {
    final previousStarted = _lastStarted;
    final started = Completer<void>();
    _lastStarted = started.future;
    final Future<T> result;
    try {
      await previousStarted;
      await _lastFinished.timeout(pluginBusyTimeout, onTimeout: () {});
      result = call();
      _lastFinished = result.then<void>((_) {}, onError: (Object _) {});
    } finally {
      started.complete();
    }
    return result;
  }

  /// Selects the plugin's backend. If the plugin is still busy, the first
  /// attempt only cancels the call it was stuck on, so it is repeated once.
  static Future<void> _setMode(InstallerMode mode) async {
    try {
      await ShizukuApkInstaller().setInstallerMode(mode);
    } on PlatformException catch (e) {
      if (e.code != 'cancelled') rethrow;
      await ShizukuApkInstaller().setInstallerMode(mode);
    }
  }

  Future<void> _applyBackend() =>
      _setMode(modeForSetting(settingsProvider.shizukuInstallerMode));

  @override
  String get modeKey => 'shizuku';

  @override
  Future<bool> canInstallSilently(App app) async => true;

  @override
  Future<bool> checkPermission() async =>
      (await _whenPluginIdle(_queryPermission))?.startsWith('granted') ?? false;

  Future<String?> _queryPermission() async {
    await _applyBackend();
    return ShizukuApkInstaller().checkPermission();
  }

  @override
  Future<void> ensurePermission() async {
    String? result;
    for (var attempt = 0; attempt < _permissionCheckAttempts; attempt++) {
      result = await _whenPluginIdle(_queryPermission);
      if (result != 'services_not_found' ||
          attempt == _permissionCheckAttempts - 1) {
        break;
      }
      await Future<void>.delayed(_permissionCheckRetryDelay);
    }
    switch (result) {
      case 'granted_owner':
      case 'granted_root':
      case 'granted_adb':
        break;
      case 'services_not_found':
        throw ObtainiumError(tr('shizukuBinderNotFound'));
      case 'old_shizuku':
        throw ObtainiumError(tr('shizukuOld'));
      case 'old_android_with_adb':
        throw ObtainiumError(tr('shizukuOldAndroidWithADB'));
      case 'denied':
        throw ObtainiumError(tr('cancelled'));
      default:
        throw ObtainiumError(tr('cancelled'));
    }
  }

  @override
  Future<InstallResult> installApk(
    List<String> apkFilePaths, {
    required String appId,
    Map<String, dynamic> installOptions = const {},
  }) async {
    final fakeInstallSource =
        installOptions['installerPackageName'] as String? ?? '';
    final requestUpdateOwnership =
        installOptions['requestUpdateOwnership'] as bool? ?? false;
    final forGalaxyStore =
        fakeInstallSource == 'com.sec.android.app.samsungapps';
    if (forGalaxyStore && settingsProvider.shizukuInstallerMode == 'dhizuku') {
      throw ObtainiumError(tr('galaxyStoreInstallSourceRequiresShizuku'));
    }
    final uris = apkFilePaths.map((p) => File(p).uri.toString()).toList();
    final code = await _whenPluginIdle(() async {
      if (forGalaxyStore) {
        await _setMode(InstallerMode.shizuku);
      } else {
        await _applyBackend();
      }
      if (uris.length > 1) {
        return ShizukuApkInstaller().installAABSplits(
          uris,
          fakeInstallSource,
          requestUpdateOwnership: requestUpdateOwnership,
        );
      }
      return ShizukuApkInstaller().installAPK(
        uris.first,
        fakeInstallSource,
        requestUpdateOwnership: requestUpdateOwnership,
      );
    });
    return InstallResult.fromPlatformCode(code);
  }
}
