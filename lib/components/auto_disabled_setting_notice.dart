import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/theme.dart';

class AutoDisabledSettingNotice extends StatelessWidget {
  const AutoDisabledSettingNotice({
    super.key,
    required this.app,
    this.onTurnOn,
    this.onKeepOff,
  });

  final App app;
  final ValueChanged<String>? onTurnOn;
  final ValueChanged<String>? onKeepOff;

  @override
  Widget build(BuildContext context) {
    final notices = activeAutoDisabledSettingNotices(app);
    if (notices.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final notice in notices.entries)
          _AutoDisabledSettingRow(
            setting: notice.key,
            reason: notice.value,
            onTurnOn: onTurnOn,
            onKeepOff: onKeepOff,
          ),
      ],
    );
  }
}

class _AutoDisabledSettingRow extends StatelessWidget {
  const _AutoDisabledSettingRow({
    required this.setting,
    required this.reason,
    this.onTurnOn,
    this.onKeepOff,
  });

  final String setting;
  final String reason;
  final ValueChanged<String>? onTurnOn;
  final ValueChanged<String>? onKeepOff;

  String get _title => setting == extractVersionFromApkSetting
      ? tr('pseudoVersionInUse')
      : tr('versionDetectionOff');

  String get _body => setting == extractVersionFromApkSetting
      ? tr('apkVersionReadingTurnedOff', args: [_reasonText(reason)])
      : tr('versionDetectionTurnedOff');

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final hasActions = onTurnOn != null || onKeepOff != null;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacings.sm),
      padding: const EdgeInsets.fromLTRB(
        AppSpacings.md,
        AppSpacings.sm,
        AppSpacings.md,
        AppSpacings.xs,
      ),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacings.sm,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: AppIconSizes.medium,
                color: cs.tertiary,
              ),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      style: tt.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacings.xxs),
                    Text(
                      _body,
                      style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (hasActions)
            OverflowBar(
              alignment: MainAxisAlignment.end,
              spacing: AppSpacings.xs,
              children: [
                if (onKeepOff != null)
                  TextButton(
                    onPressed: () => onKeepOff!(setting),
                    child: Text(tr('keepOff')),
                  ),
                if (onTurnOn != null)
                  TextButton(
                    onPressed: () => onTurnOn!(setting),
                    child: Text(tr('turnOn')),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

String _reasonText(String reason) {
  return switch (reason) {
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
