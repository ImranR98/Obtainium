import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';

bool _showingSettingNotices = false;

String _settingName(String setting) {
  if (setting == versionDetectionSetting) {
    return tr('versionDetectionSettingName');
  }
  return tr('extractVersionFromApk');
}

String _reasonText(String reason) {
  return switch (reason) {
    versionFormatMismatchReason => tr(
      'settingChangeReasonVersionFormatMismatch',
    ),
    'rangeUnsupported' => tr('settingChangeReasonRangeUnsupported'),
    'notAnApk' => tr('settingChangeReasonNotAnApk'),
    'noVersion' => tr('settingChangeReasonNoVersion'),
    'compressedBundle' => tr('settingChangeReasonCompressedBundle'),
    'resourceReference' => tr('settingChangeReasonResourceReference'),
    'malformedArchive' => tr('settingChangeReasonMalformedArchive'),
    'malformedManifest' => tr('settingChangeReasonMalformedManifest'),
    'unsupportedZip' => tr('settingChangeReasonUnsupportedZip'),
    _ => tr('settingChangeReasonUnknown'),
  };
}

Future<bool> showPendingSettingNotices(
  BuildContext context,
  AppsProvider appsProvider, {
  String? appId,
}) async {
  if (_showingSettingNotices) return false;
  final lifecycleState = WidgetsBinding.instance.lifecycleState;
  if (lifecycleState != null && lifecycleState != AppLifecycleState.resumed) {
    return false;
  }
  final route = ModalRoute.of(context);
  if (route != null && !route.isCurrent) return false;
  final notices = appsProvider.pendingSettingNotices
      .where((notice) => appId == null || notice.appId == appId)
      .toList();
  if (notices.isEmpty) return true;

  _showingSettingNotices = true;
  try {
    final entries = notices.map((notice) {
      final app = appsProvider.apps[notice.appId]?.app;
      return (notice: notice, appName: app?.finalName ?? notice.appId);
    }).toList();
    final isTV = context.read<SettingsProvider>().isTV;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(tr('settingChangedAutomatically')),
          scrollable: true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final entry in entries) ...[
                Text(
                  tr(
                    'settingChangedAutomaticallyBody',
                    args: [
                      entry.appName,
                      _settingName(entry.notice.setting),
                      _reasonText(entry.notice.reason),
                    ],
                  ),
                ),
                if (entry.notice.setting == extractVersionFromApkSetting) ...[
                  const SizedBox(height: 4),
                  Text(tr('pseudoVersioningFallback')),
                ],
                const SizedBox(height: 12),
              ],
            ],
          ),
          actions: [
            FilledButton.tonal(
              autofocus: isTV,
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(tr('ok')),
            ),
          ],
        );
      },
    );
    final appsToSave = <App>[];
    for (final notice in notices) {
      final app = appsProvider.apps[notice.appId]?.app;
      if (app == null) continue;
      final current = autoDisabledSettingNotices(app.additionalSettings);
      if (current[notice.setting] != notice.reason) continue;
      final settings = Map<String, dynamic>.from(app.additionalSettings);
      removeAutoDisabledSettingNotice(settings, notice.setting);
      appsToSave.add(app.copyWith(additionalSettings: settings));
    }
    if (appsToSave.isNotEmpty) {
      try {
        await appsProvider.saveApps(
          appsToSave,
          attemptToCorrectInstallStatus: false,
          reuseInstalledInfo: true,
        );
      } catch (e, stackTrace) {
        AppLogger.error(
          e,
          stackTrace: stackTrace,
          message: 'Failed to clear auto-disabled setting notices',
        );
      }
    }
    return true;
  } finally {
    _showingSettingNotices = false;
  }
}
