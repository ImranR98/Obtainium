import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/utils/locale_utils.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/signing_cert_utils.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

String appInstalledVersionText(App? app) {
  final installed = app?.installedVersion;
  if (installed == null) return tr('notInstalled');
  final upToDate = installed == app?.latestVersion;
  return '$installed ${tr('installed')}${upToDate ? ' / ${tr('latest')}' : ''}';
}

class CertificateHashText extends StatelessWidget {
  final String packageName;
  final String hash;

  const CertificateHashText({
    super.key,
    required this.packageName,
    required this.hash,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tr('copyToClipboard'),
      child: GestureDetector(
        onTap: () {
          unawaited(
            SharePlus.instance.share(
              ShareParams(text: certHashShareText(packageName, hash)),
            ),
          );
        },
        onLongPress: () {
          copyToClipboard(context, hash);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Text(hash, style: Theme.of(context).textTheme.bodySmall),
        ),
      ),
    );
  }
}

class AppHeaderCard extends StatelessWidget {
  final Widget icon;
  final String name;
  final String author;
  final VoidCallback? onOpen;
  final bool isTV;

  const AppHeaderCard({
    super.key,
    required this.icon,
    required this.name,
    required this.author,
    this.onOpen,
    this.isTV = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final content = Padding(
      padding: AppPaddings.cardInner,
      child: Row(
        children: [
          icon,
          const SizedBox(width: AppSpacings.lg),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: tt.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 2),
                Text(
                  tr('byX', args: [author]),
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (onOpen != null) ...[
            const SizedBox(width: AppSpacings.md),
            ExcludeSemantics(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacings.md,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: cs.secondaryContainer,
                  borderRadius: BorderRadius.circular(AppRadii.small),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.play_arrow,
                      size: 18,
                      color: cs.onSecondaryContainer,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      tr('open'),
                      style: tt.labelLarge?.copyWith(
                        color: cs.onSecondaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
    if (onOpen == null) return content;
    final button = Semantics(
      button: true,
      label: tr('openApp', args: [name]),
      onTap: onOpen,
      excludeSemantics: true,
      child: InkWell(onTap: onOpen, child: content),
    );
    return isTV
        ? TvFocusRing(borderRadius: connectedTileBigRadius, child: button)
        : button;
  }
}

class AppInfoDialog extends StatelessWidget {
  final AppInMemory app;
  final AppsProvider appsProvider;

  const AppInfoDialog({
    super.key,
    required this.app,
    required this.appsProvider,
  });

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final isTV = context.read<SettingsProvider>().isTV;
    return AlertDialog(
      scrollable: true,
      title: Text(app.name),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (app.icon != null)
            Center(child: AppIcon(bytes: app.icon, size: 56, radius: 14))
          else
            const SizedBox.shrink(),
          const SizedBox(height: 12),
          Text(
            app.name,
            style: textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
          ),
          Text(
            tr('byX', args: [app.author]),
            style: textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          Tooltip(
            message: tr('copyToClipboard'),
            child: GestureDetector(
              onLongPress: () {
                copyToClipboard(context, app.app.url);
              },
              child: LinkText(
                text: app.app.url,
                url: app.app.url,
                style: textTheme.labelSmall,
              ),
            ),
          ),
          Text(app.app.id, style: textTheme.labelSmall),
          const SizedBox(height: AppSpacings.elementGap),
          Text(appInstalledVersionText(app.app), style: textTheme.bodyMedium),
          Text(
            tr(
              'lastUpdateCheckX',
              args: [
                app.app.lastUpdateCheck
                        ?.toLocal()
                        .toString()
                        .split('.')
                        .first ??
                    tr('never'),
              ],
            ),
            style: textTheme.bodySmall,
          ),
        ],
      ),
      actions: [
        FilledButton.tonal(
          autofocus: isTV,
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('continue')),
        ),
      ],
    );
  }
}

class AppFilePicker extends StatefulWidget {
  const AppFilePicker({
    super.key,
    required this.app,
    this.initVal,
    this.archs,
    this.pickAnyAsset = false,
    this.apkAbis = const {},
  });

  final App app;
  final MapEntry<String, String>? initVal;
  final List<String>? archs;
  final bool pickAnyAsset;
  final Map<String, List<String>> apkAbis;

  @override
  State<AppFilePicker> createState() => _AppFilePickerState();
}

class _AppFilePickerState extends State<AppFilePicker> {
  MapEntry<String, String>? fileUrl;

  String? _abiLabel(String url) {
    final abis = widget.apkAbis[url];
    if (abis == null) return null;
    return abis.isEmpty
        ? tr('universalApk')
        : tr('apkAbi', args: [list2FriendlyString(abis)]);
  }

  @override
  Widget build(BuildContext context) {
    final isTV = context.read<SettingsProvider>().isTV;
    var urlsToSelectFrom = widget.app.apkUrls;
    if (widget.pickAnyAsset) {
      urlsToSelectFrom = [...urlsToSelectFrom, ...widget.app.otherAssetUrls];
    }
    fileUrl ??=
        widget.initVal ??
        (urlsToSelectFrom.isNotEmpty ? urlsToSelectFrom.first : null);
    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.pickAnyAsset
            ? tr('selectX', args: [lowerCaseIfEnglish(tr('releaseAsset'))])
            : tr('pickAnAPK'),
      ),
      content: fileUrl == null
          ? const SizedBox.shrink()
          : RadioGroup<String>(
              groupValue: fileUrl!.value,
              onChanged: (String? val) {
                setState(() {
                  fileUrl = urlsToSelectFrom.isNotEmpty
                      ? urlsToSelectFrom.firstWhere(
                          (e) => e.value == val,
                          orElse: () => urlsToSelectFrom.first,
                        )
                      : fileUrl;
                });
              },
              child: Column(
                children: [
                  urlsToSelectFrom.length > 1
                      ? Text(
                          tr(
                            'appHasMoreThanOnePackage',
                            args: [widget.app.finalName],
                          ),
                        )
                      : const SizedBox.shrink(),
                  const SizedBox(height: 16),
                  if (isTV)
                    ...urlsToSelectFrom.asMap().entries.map((entry) {
                      final abiLabel = _abiLabel(entry.value.value);
                      return ListTile(
                        leading: Radio<String>(value: entry.value.value),
                        title: Text(entry.value.key),
                        subtitle: abiLabel == null ? null : Text(abiLabel),
                        selected: fileUrl?.value == entry.value.value,
                        onTap: () {
                          setState(() {
                            fileUrl = entry.value;
                          });
                        },
                      );
                    })
                  else
                    ...urlsToSelectFrom.map((u) {
                      final abiLabel = _abiLabel(u.value);
                      return RadioListTile<String>(
                        title: Text(u.key),
                        subtitle: abiLabel == null ? null : Text(abiLabel),
                        value: u.value,
                      );
                    }),
                  if (widget.archs != null) const SizedBox(height: 16),
                  if (widget.archs != null)
                    Text(
                      widget.archs!.length == 1
                          ? tr('deviceSupportsXArch', args: [widget.archs![0]])
                          : tr('deviceSupportsFollowingArchs') +
                                list2FriendlyString(
                                  widget.archs!.map((e) => '\'$e\'').toList(),
                                ),
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                ],
              ),
            ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop(null);
          },
          child: Text(tr('cancel')),
        ),
        FilledButton(
          // On TV, start on Continue so one press of OK installs the
          // preselected (recommended) APK. Focusing the first row instead
          // made OK pick that row, even when another one was recommended.
          autofocus: isTV,
          onPressed: fileUrl != null
              ? () {
                  context.read<SettingsProvider>().selectionClick();
                  Navigator.of(context).pop(fileUrl);
                }
              : null,
          child: Text(tr('continue')),
        ),
      ],
    );
  }
}

class APKOriginWarningDialog extends StatefulWidget {
  const APKOriginWarningDialog({
    super.key,
    required this.sourceUrl,
    required this.apkUrl,
  });

  final String sourceUrl;
  final String apkUrl;

  @override
  State<APKOriginWarningDialog> createState() => _APKOriginWarningDialogState();
}

class _APKOriginWarningDialogState extends State<APKOriginWarningDialog> {
  bool _dontShowAgain = false;

  @override
  Widget build(BuildContext context) {
    final isTV = context.read<SettingsProvider>().isTV;
    return AlertDialog(
      scrollable: true,
      title: Text(tr('warning')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            tr(
              'sourceIsXButPackageFromYPrompt',
              args: [
                Uri.parse(widget.sourceUrl).host,
                Uri.parse(widget.apkUrl).host,
              ],
            ),
          ),
          const SizedBox(height: AppSpacings.elementGap),
          CheckboxListTile(
            autofocus: isTV,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _dontShowAgain,
            onChanged: (v) => setState(() => _dontShowAgain = v ?? false),
            title: Text(tr('dontShowAgain')),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop(null);
          },
          child: Text(tr('cancel')),
        ),
        FilledButton(
          autofocus: !isTV,
          onPressed: () {
            final sp = context.read<SettingsProvider>();
            sp.selectionClick();
            if (_dontShowAgain) {
              sp.hideAPKOriginWarning = true;
            }
            Navigator.of(context).pop(true);
          },
          child: Text(tr('continue')),
        ),
      ],
    );
  }
}

/// Warns that the downloaded APK's signing certificate does not match the
/// expected hash (user-provided) or the installed app's certificate. Pops
/// `true` to install anyway; hard blocks only allow cancelling.
class SigningCertMismatchDialog extends StatelessWidget {
  const SigningCertMismatchDialog({
    super.key,
    required this.appName,
    required this.expectedHashes,
    required this.actualHashes,
    required this.hardBlock,
  });

  final String appName;
  final List<String> expectedHashes;
  final List<String> actualHashes;

  /// A user-provided expected hash did not match, so the install is refused
  /// without offering an "install anyway" escape hatch.
  final bool hardBlock;

  @override
  Widget build(BuildContext context) {
    final isTV = context.read<SettingsProvider>().isTV;
    final textTheme = Theme.of(context).textTheme;

    Widget hashBlock(String label, List<String> hashes) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: textTheme.labelMedium),
        if (hashes.isEmpty)
          Text(tr('none'), style: textTheme.bodySmall)
        else
          for (final hash in hashes) Text(hash, style: textTheme.bodySmall),
      ],
    );

    return AlertDialog(
      scrollable: true,
      title: Text(tr('signingCertMismatchTitle')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hardBlock
                ? tr('signingCertMismatchHardBlockBody', args: [appName])
                : tr('signingCertMismatchWarningBody', args: [appName]),
          ),
          const SizedBox(height: 12),
          hashBlock(tr('expectedSigningCertHash'), expectedHashes),
          const SizedBox(height: AppSpacings.elementGap),
          hashBlock(tr('actualSigningCertHash'), actualHashes),
        ],
      ),
      actions: [
        if (!hardBlock)
          TextButton(
            onPressed: () {
              context.read<SettingsProvider>().selectionClick();
              Navigator.of(context).pop(false);
            },
            child: Text(tr('dontInstall')),
          ),
        FilledButton(
          autofocus: !isTV,
          onPressed: () {
            context.read<SettingsProvider>().selectionClick();
            Navigator.of(context).pop(!hardBlock);
          },
          child: Text(hardBlock ? tr('ok') : tr('installAnyway')),
        ),
      ],
    );
  }
}
