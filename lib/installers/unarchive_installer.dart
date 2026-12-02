import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/installers/installer.dart';
import 'package:obtainium/providers/archive_bridge.dart';
import 'package:obtainium/providers/source_provider.dart';

class UnarchiveInstaller extends Installer {
  final ArchiveBridge bridge;

  UnarchiveInstaller(super.settingsProvider, {ArchiveBridge? bridge})
    : bridge = bridge ?? ArchiveBridge.instance;

  @override
  String get modeKey => 'unarchive';

  @override
  Future<bool> canInstallSilently(App app) async => true;

  @override
  Future<bool> checkPermission() async => true;

  @override
  Future<void> ensurePermission() async {}

  @override
  Future<InstallResult> installApk(
    List<String> apkFilePaths, {
    required String appId,
    Map<String, dynamic> installOptions = const {},
  }) async {
    final result = await bridge.installUnarchiveSession(appId, apkFilePaths);
    if (!result.isSuccess) {
      AppLogger.warn(
        'Unarchive install for $appId failed with status ${result.status}: ${result.message}',
      );
      return InstallResult.error(result.status);
    }
    return InstallResult.success();
  }
}
