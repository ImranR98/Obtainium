import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/install_utils.dart';
import 'package:obtainium/installers/installer.dart';
import 'package:obtainium/providers/external_install_bridge.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:shizuku_apk_installer/shizuku_apk_installer.dart';

/// How many times to re-check a transiently unavailable Shizuku/Dhizuku binder
/// before reporting that the service is not running.
const int _permissionCheckAttempts = 4;

/// Delay between transient binder availability checks.
const Duration _permissionCheckRetryDelay = Duration(milliseconds: 500);

/// Per-app setting: hand the APK to Android's package installer, started by
/// the shell, instead of committing the install through Shizuku, with Google
/// Play as the installer of record unless another store is chosen.
const String throughPackageInstallerSetting = 'shizukuThroughPackageInstaller';

/// The installer of record for an install through Android's package
/// installer: [chosen] when a store is chosen, else Google Play, the one
/// Android Auto accepts.
String packageInstallerSource(String chosen) =>
    chosen.isEmpty ? 'com.android.vending' : chosen;

/// Confirmation window (at 500ms intervals) after a package installer
/// handoff reports an install, and the single check after an inconclusive one.
const int _confirmAttempts = 60;
const int _singleCheckAttempts = 2;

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

  Future<void> _applyBackend() => ShizukuApkInstaller().setInstallerMode(
    modeForSetting(settingsProvider.shizukuInstallerMode),
  );

  @override
  String get modeKey => 'shizuku';

  /// Android's package installer always asks to confirm.
  @override
  Future<bool> canInstallSilently(App app) async =>
      !app.settings.getBool(throughPackageInstallerSetting);

  @override
  Future<bool> checkPermission() async {
    await _applyBackend();
    return (await ShizukuApkInstaller().checkPermission())?.startsWith(
          'granted',
        ) ??
        false;
  }

  @override
  Future<void> ensurePermission() async {
    String? result;
    for (var attempt = 0; attempt < _permissionCheckAttempts; attempt++) {
      await _applyBackend();
      result = await ShizukuApkInstaller().checkPermission();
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
    if (installOptions['throughPackageInstaller'] == true) {
      return _installThroughPackageInstaller(
        apkFilePaths,
        appId,
        packageInstallerSource(fakeInstallSource),
      );
    }
    if (fakeInstallSource == 'com.sec.android.app.samsungapps') {
      if (settingsProvider.shizukuInstallerMode == 'dhizuku') {
        throw ObtainiumError(tr('galaxyStoreInstallSourceRequiresShizuku'));
      }
      await ShizukuApkInstaller().setInstallerMode(InstallerMode.shizuku);
    } else {
      await _applyBackend();
    }
    final uris = apkFilePaths.map((p) => File(p).uri.toString()).toList();
    int? code;
    if (uris.length > 1) {
      code = await ShizukuApkInstaller().installAABSplits(
        uris,
        fakeInstallSource,
        requestUpdateOwnership: requestUpdateOwnership,
      );
    } else {
      code = await ShizukuApkInstaller().installAPK(
        uris.first,
        fakeInstallSource,
        requestUpdateOwnership: requestUpdateOwnership,
      );
    }
    return InstallResult.fromPlatformCode(code);
  }

  /// Installs through Android's package installer, opened by the shell
  /// through Shizuku. Android then records the package installer as the
  /// initiating package and keeps [installSource] as the installer of record,
  /// as for an install from Google Play; Android Auto on car head units lists
  /// apps from outside Google Play only then. A session committed through
  /// Shizuku is initiated by the shell instead.
  Future<InstallResult> _installThroughPackageInstaller(
    List<String> apkFilePaths,
    String appId,
    String installSource,
  ) async {
    if (settingsProvider.shizukuInstallerMode == 'dhizuku') {
      throw ObtainiumError(tr('throughPackageInstallerRequiresShizuku'));
    }
    if (apkFilePaths.length != 1) {
      throw ObtainiumError(tr('throughPackageInstallerSingleApk'));
    }
    final baseline = await captureInstallBaseline(appId);
    final uri = await ExternalInstallerBridge.instance.contentUriForFile(
      apkFilePaths.first,
    );
    if (uri == null) {
      throw ObtainiumError(tr('badDownload'));
    }
    await _applyBackend();
    final bridge = ExternalInstallerBridge.instance;
    final watch = bridge.watchPackageInstall(
      uri: uri,
      expectedPackageName: appId,
    );
    final error = await ShizukuApkInstaller().openPackageInstaller(
      uri,
      installerPackageName: installSource,
    );
    if (error != null) {
      await bridge.stopWatchingPackageInstall();
      await watch;
      throw ObtainiumError(error);
    }
    final result = await watch;
    final verified = await waitForPackageInstall(
      appId,
      baseline,
      attempts: result.installed ? _confirmAttempts : _singleCheckAttempts,
    );
    return verified ? InstallResult.success() : InstallResult.cancelled();
  }
}
