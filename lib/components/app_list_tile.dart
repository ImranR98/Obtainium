import 'dart:async';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/main.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/utils/format_utils.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/update_health.dart';
import 'package:obtainium/utils/nav_helper.dart';
// AppsFilter and AppListBuilder are defined below in this file.
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher_string.dart';

final RegExp _changelogUrlRegEx = RegExp(
  '(http|ftp|https)://([\\w_-]+(?:(?:\\.[\\w_-]+)+))([\\w.,@?^=%&:/~+#-]*[\\w@?^=%&/~+#-])?',
);

String resolveChangeLogLink(App app, AppSource appSource, String href) {
  if (href.startsWith('http://') || href.startsWith('https://')) return href;
  final release = appSource is GitHub
      ? Uri.tryParse(app.releaseUrl ?? '')
      : null;
  final link = Uri.tryParse(href);
  if (release != null &&
      release.path.contains('/releases/tag/') &&
      link != null &&
      !link.hasScheme) {
    if (link.hasAuthority || link.path.isEmpty || link.path.startsWith('/')) {
      return release.resolveUri(link).toString();
    }
    return '${release.toString().replaceFirst('/releases/tag/', '/blob/')}'
        '${Uri(path: '/').resolveUri(link)}';
  }
  return '${Uri.parse(app.url).origin}/$href';
}

void showChangeLogDialog(
  BuildContext context,
  App app,
  String? changesUrl,
  AppSource appSource,
  String changeLog,
) {
  showDialog(
    context: context,
    builder: (BuildContext context) {
      return GeneratedFormModal(
        title: tr('changes'),
        items: const [],
        message: app.latestVersion,
        additionalWidgets: [
          changesUrl != null
              ? LinkText(
                  text: changesUrl,
                  url: changesUrl,
                  style: const TextStyle(fontStyle: FontStyle.italic),
                )
              : const SizedBox.shrink(),
          changesUrl != null
              ? const SizedBox(height: 16)
              : const SizedBox.shrink(),
          appSource.changeLogIfAnyIsMarkDown
              ? LegacyMaterialBridge(
                  child: MarkdownBody(
                    styleSheet: MarkdownStyleSheet(
                      blockquoteDecoration: BoxDecoration(
                        color: Theme.of(context).cardColor,
                      ),
                    ),
                    data: changeLog,
                    softLineBreak: true,
                    onTapLink: (text, href, title) {
                      if (href != null) {
                        unawaited(
                          launchUrlString(
                            resolveChangeLogLink(app, appSource, href),
                            mode: LaunchMode.externalApplication,
                          ),
                        );
                      }
                    },
                    extensionSet: md.ExtensionSet(
                      md.ExtensionSet.gitHubFlavored.blockSyntaxes,
                      [
                        md.EmojiSyntax(),
                        ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
                      ],
                    ),
                  ),
                )
              : Text(changeLog),
        ],
        singleNullReturnButton: tr('ok'),
      );
    },
  );
}

VoidCallback? getChangeLogFn(BuildContext context, App app) {
  String? changesUrl;
  String? changeLog = app.changeLog;
  final trimmedChangeLog = changeLog?.trim() ?? '';
  final urlMatch = _changelogUrlRegEx.firstMatch(trimmedChangeLog);
  if (urlMatch != null &&
      urlMatch.start == 0 &&
      urlMatch.end == trimmedChangeLog.length) {
    changesUrl = trimmedChangeLog;
    changeLog = null;
  }
  if (changeLog == null &&
      changesUrl == null &&
      (app.releaseUrl == null || app.releaseUrl!.isEmpty)) {
    return null;
  }
  return () {
    final appSource = SourceProvider().getSource(
      app.url,
      overrideSource: app.overrideSource,
    );
    changesUrl ??= app.releaseUrl;
    changesUrl ??= appSource.changeLogPageFromStandardUrl(app.url);
    if (changeLog != null) {
      showChangeLogDialog(context, app, changesUrl, appSource, changeLog);
    } else if (changesUrl != null) {
      unawaited(
        launchUrlString(changesUrl!, mode: LaunchMode.externalApplication),
      );
    }
  };
}

class AppIconWidget extends StatefulWidget {
  final String appId;
  final bool installed;
  final AppsProvider appsProvider;
  final double size;

  const AppIconWidget({
    super.key,
    required this.appId,
    required this.installed,
    required this.appsProvider,
    this.size = 44,
  });

  @override
  State<AppIconWidget> createState() => _AppIconWidgetState();
}

class _AppIconWidgetState extends State<AppIconWidget> {
  late Future<void> _iconFuture;

  @override
  void initState() {
    super.initState();
    _iconFuture = widget.appsProvider.updateAppIcon(widget.appId);
  }

  @override
  void didUpdateWidget(AppIconWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.appId != oldWidget.appId ||
        widget.appsProvider.apps[widget.appId]?.icon !=
            widget.appsProvider.apps[oldWidget.appId]?.icon) {
      _iconFuture = widget.appsProvider.updateAppIcon(widget.appId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.appsProvider.apps[widget.appId]?.name ?? '';
    final labelName = name.isEmpty ? tr('app') : name;
    void openDetails() {
      NavHelper.pushAppPage(
        context,
        widget.appId,
        showOppositeOfPreferredView: true,
      );
    }

    return AppIconAction(
      semanticLabel: widget.installed
          ? tr('openApp', args: [labelName])
          : labelName,
      enabled: widget.installed,
      onTap: widget.installed
          ? () => packageManager.openApp(widget.appId)
          : null,
      onLongPress: openDetails,
      child: FutureBuilder(
        future: _iconFuture,
        builder: (ctx, val) => AppIcon(
          bytes: widget.appsProvider.apps[widget.appId]?.icon,
          size: widget.size,
          dimmed: !widget.installed,
        ),
      ),
    );
  }
}

/// Card-wrapped app row used by the main apps list, reused by other lists of
/// apps (e.g. Update health) so their spacing matches.
class AppListRowCard extends StatelessWidget {
  final Widget child;

  const AppListRowCard({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: AppPaddings.listOuter,
      child: Card(clipBehavior: Clip.antiAlias, child: child),
    );
  }
}

/// Density-dependent [ListTile] metrics of app rows, derived from the user's
/// app-list density setting. Shared so other app lists match the main one.
class AppTileMetrics {
  final AppListDensity density;

  const AppTileMetrics(this.density);

  bool get isCompact => density == AppListDensity.compact;
  bool get isDense => density == AppListDensity.dense;
  bool get isStandard => density == AppListDensity.standard;

  VisualDensity? get visualDensity =>
      isStandard ? null : const VisualDensity(horizontal: -4, vertical: -4);

  double get minVerticalPadding => isDense ? 0 : (isCompact ? 2 : 4);

  double get iconSize => isCompact ? 36 : 44;
}

class AppListTile extends StatelessWidget {
  final AppInMemory appInMemory;
  final SettingsProvider settingsProvider;
  final AppsProvider appsProvider;

  final bool multiSelected;

  final bool detailSelected;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback onToggleSelected;

  /// On TV, the row checkbox is only shown while the list is in selection
  /// mode. Outside of it, tapping the tile opens the app instead.
  final bool selectionMode;

  /// Shape for the tile's selection/pinned highlight, so it matches the
  /// enclosing card's (or group segment's) corners. Falls back to the theme.
  final BorderRadius? borderRadius;

  const AppListTile({
    super.key,
    required this.appInMemory,
    required this.settingsProvider,
    required this.appsProvider,
    required this.multiSelected,
    required this.detailSelected,
    required this.autofocus,
    required this.onTap,
    required this.onToggleSelected,
    this.selectionMode = false,
    this.borderRadius,
  });

  App get _app => appInMemory.app;

  Widget _updateButton(BuildContext context) {
    final trackOnly = _app.settings.getBool('trackOnly');
    final cs = Theme.of(context).colorScheme;
    final onPressed = appsProvider.areDownloadsRunning()
        ? null
        : () {
            settingsProvider.heavyImpact();
            appsProvider
                .downloadAndInstallLatestApps([
                  _app.id,
                ], appNavigatorKey.currentContext)
                .then((res) {
                  if (res.isNotEmpty && context.mounted) {
                    final np = context.read<NotificationsProvider>();
                    np.cancel(updateNotificationId);
                    np.cancel(
                      SilentUpdateAttemptNotification(
                        [],
                        id: res[0].hashCode,
                      ).id,
                    );
                  }
                })
                .catchError((e) {
                  final ctx = context.mounted
                      ? context
                      : appNavigatorKey.currentContext;
                  if (ctx != null && ctx.mounted) showError(e, ctx);
                });
          };
    return IconButton.filled(
      onPressed: onPressed,
      tooltip: trackOnly ? tr('markUpdated') : tr('update'),
      style: IconButton.styleFrom(
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        disabledBackgroundColor: cs.onSurface.withValues(alpha: 0.12),
        disabledForegroundColor: cs.onSurface.withValues(alpha: 0.38),
        visualDensity: VisualDensity.compact,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(AppRadii.medium),
        ),
      ),
      icon: Icon(trackOnly ? Icons.check_rounded : Icons.download_rounded),
    );
  }

  Widget _authorText() {
    return Text(
      tr('byX', args: [appInMemory.author]),
      maxLines: 1,
      style: TextStyle(
        overflow: TextOverflow.ellipsis,
        fontWeight: _app.pinned ? FontWeight.bold : FontWeight.normal,
      ),
    );
  }

  Widget _repoMovedRow(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final infoColor = colorScheme.primary.withValues(alpha: 0.7);
    final textColor = colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.info_outline, color: infoColor, size: AppIconSizes.small),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              tr('repoRenamed'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style:
                  Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: textColor) ??
                  TextStyle(color: textColor, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final showChangesFn = getChangeLogFn(context, _app);
    final hasUpdate = !_app.disabled && isAppUpdateable(_app, settingsProvider);
    final isTV = settingsProvider.isTV;
    final updateHealthConfig = resolveUpdateHealthConfig(
      _app.additionalSettings,
      settingsProvider,
    );
    final updateHealthReasons = settingsProvider.showUpdateHealthIndicator
        ? evaluateUpdateHealthReasons(_app, updateHealthConfig)
        : const <UpdateHealthReason>[];
    final showUpdateHealthIndicator =
        updateHealthReasons.isNotEmpty &&
        !_app.disabled &&
        !_app.hasPendingRepoRename &&
        !isUpdateHealthIgnored(_app);
    final showSkippedIndicator =
        !_app.disabled && isUpdateSkipped(_app, settingsProvider);
    final hasAutoDisabledSetting = activeAutoDisabledSettingNotices(
      _app,
    ).isNotEmpty;
    final Widget trailingRow = LayoutBuilder(
      builder: (_, constraints) => Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (hasUpdate) ...[
            // On TV, keep the tile a single focus stop: updating is available
            // from the detail pane and the list's update banner.
            if (isTV)
              ExcludeFocus(child: _updateButton(context))
            else
              _updateButton(context),
            const SizedBox(width: AppSpacings.elementGap),
          ],
          if (isTV)
            ExcludeFocus(
              child: _VersionLabel(
                appInMemory: appInMemory,
                settingsProvider: settingsProvider,
                maxWidth: math.min(constraints.maxWidth / 3, 200),
                showChangesFn: showChangesFn,
              ),
            )
          else
            _VersionLabel(
              appInMemory: appInMemory,
              settingsProvider: settingsProvider,
              maxWidth: math.min(constraints.maxWidth / 3, 200),
              showChangesFn: showChangesFn,
            ),
        ],
      ),
    );

    final disableSwipe = settingsProvider.disableSwipeActions;

    final transparent = Colors.transparent.toARGB32();
    final categories = _app.categories;
    final List<double> stops = [
      if (categories.isNotEmpty)
        ...List.generate(categories.length, (i) => i / categories.length),
      1.0,
    ];
    final appId = _app.id;
    final installed = _app.installedVersion;
    final trackOnly = _app.settings.getBool('trackOnly');
    final canInstall = installed == null && !trackOnly;
    final canUpdate = hasUpdate && !trackOnly;
    final cs = Theme.of(context).colorScheme;

    final swipeBackground = canInstall
        ? Container(
            color: cs.primaryContainer,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 24),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.install_mobile, color: cs.onPrimaryContainer),
                const SizedBox(width: AppSpacings.elementGap),
                Text(
                  tr('install'),
                  style: TextStyle(color: cs.onPrimaryContainer),
                ),
              ],
            ),
          )
        : canUpdate
        ? Container(
            color: cs.primaryContainer,
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.only(left: 24),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.system_update_alt_rounded,
                  color: cs.onPrimaryContainer,
                ),
                const SizedBox(width: AppSpacings.elementGap),
                Text(
                  tr('update'),
                  style: TextStyle(color: cs.onPrimaryContainer),
                ),
              ],
            ),
          )
        : null;

    // TODO: Consider using the `child` parameter of ValueListenableBuilder
    // to cache the built widget tree and avoid rebuilds when only the
    // downloadProgress changes.
    return ValueListenableBuilder<double?>(
      valueListenable: appInMemory.downloadProgressNotifier,
      builder: (context, downloadProgress, child) {
        final tileChild = Semantics(
          customSemanticsActions: <CustomSemanticsAction, VoidCallback>{
            if (canInstall || canUpdate)
              CustomSemanticsAction(
                label: canUpdate ? tr('update') : tr('install'),
              ): () {
                if (!appsProvider.areDownloadsRunning()) {
                  appsProvider
                      .downloadAndInstallLatestApps([
                        appId,
                      ], appNavigatorKey.currentContext)
                      .catchError((e) {
                        final ctx = context.mounted
                            ? context
                            : appNavigatorKey.currentContext;
                        if (ctx != null && ctx.mounted) showError(e, ctx);
                        return <String>[];
                      });
                }
              },
            CustomSemanticsAction(label: tr('remove')): () {
              appsProvider.removeAppsWithModal(context, [_app]);
            },
          },
          child: Container(
            decoration: BoxDecoration(
              gradient: categories.isEmpty
                  ? null
                  : LinearGradient(
                      stops: stops,
                      begin: const Alignment(-1, 0),
                      end: const Alignment(-0.97, 0),
                      colors: [
                        ...categories.map(
                          (e) => Color(
                            settingsProvider.categories[e] ?? transparent,
                          ).withAlpha(255),
                        ),
                        Color(transparent),
                      ],
                    ),
            ),
            child: () {
              final metrics = AppTileMetrics(settingsProvider.appListDensity);
              final tileShape = borderRadius != null
                  ? RoundedSuperellipseBorder(borderRadius: borderRadius!)
                  : Theme.of(context).listTileTheme.shape;
              final tile = ListTile(
                autofocus: autofocus,
                shape: tileShape,
                tileColor: _app.pinned
                    ? Theme.of(
                        context,
                      ).colorScheme.onSurface.withValues(alpha: 0.10)
                    : Colors.transparent,
                selectedTileColor: Theme.of(context).colorScheme.primary
                    .withValues(alpha: _app.pinned ? 0.2 : 0.1),
                selected: multiSelected || detailSelected,
                visualDensity: metrics.visualDensity,
                minVerticalPadding: metrics.minVerticalPadding,
                dense: metrics.isDense,
                leading: metrics.isDense
                    ? null
                    : () {
                        final icon = AppIconWidget(
                          appId: _app.id,
                          installed: appInMemory.installedInfo != null,
                          appsProvider: appsProvider,
                          size: metrics.iconSize,
                        );
                        // Keep TV rows a single focus stop: the icon's own
                        // InkWell must not become a separate focus target.
                        return isTV ? ExcludeFocus(child: icon) : icon;
                      }(),
                onLongPress: () {
                  settingsProvider.selectionClick();
                  onToggleSelected();
                },
                title: Row(
                  children: [
                    Flexible(
                      child: Text(
                        maxLines: 1,
                        appInMemory.name,
                        style: TextStyle(
                          overflow: TextOverflow.ellipsis,
                          fontWeight: _app.pinned
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                    if (showUpdateHealthIndicator)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message: updateHealthReasons
                              .map(
                                (r) => updateHealthReasonLabel(
                                  r,
                                  _app,
                                  updateHealthConfig,
                                ),
                              )
                              .join('\n'),
                          child: Icon(
                            Icons.warning_amber_rounded,
                            size: AppIconSizes.small,
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    if (showSkippedIndicator)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message:
                              '${_app.latestVersion} ${tr('latest')} '
                              '(${tr('versionSkipped')})',
                          child: Icon(
                            Icons.skip_next_rounded,
                            size: AppIconSizes.small,
                            color: Theme.of(
                              context,
                            ).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    if (hasAutoDisabledSetting)
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Tooltip(
                          message: tr('autoDisabledSettingIndicator'),
                          child: Icon(
                            Icons.info_outline,
                            size: AppIconSizes.small,
                            color: Theme.of(context).colorScheme.tertiary,
                          ),
                        ),
                      ),
                  ],
                ),
                subtitle: metrics.isDense
                    ? null
                    : _app.hasPendingRepoRename
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [_authorText(), _repoMovedRow(context)],
                      )
                    : _authorText(),
                trailing: downloadProgress != null
                    ? DownloadProgressTrailing(
                        progress: downloadProgress,
                        receivedBytes: appInMemory.downloadReceivedBytes,
                        totalBytes: appInMemory.downloadTotalBytes,
                        onCancel: downloadProgress >= 0
                            ? () => appsProvider.cancelDownload(appId)
                            : null,
                      )
                    : trailingRow,
                onTap: onTap,
              );
              final tileChild = _app.disabled
                  ? Opacity(opacity: 0.5, child: tile)
                  : tile;
              if (settingsProvider.isTV) {
                return TvFocusRing(
                  borderRadius:
                      borderRadius?.topLeft.x ?? connectedTileBigRadius,
                  shape: tileShape,
                  child: Row(
                    children: [
                      if (selectionMode)
                        ExcludeFocus(
                          child: Checkbox(
                            value: multiSelected,
                            onChanged: (_) {
                              settingsProvider.selectionClick();
                              onToggleSelected();
                            },
                          ),
                        ),
                      Expanded(child: tileChild),
                    ],
                  ),
                );
              }
              return tileChild;
            }(),
          ),
        );

        return disableSwipe || downloadProgress != null
            ? tileChild
            : Dismissible(
                key: ValueKey(appId),
                direction: DismissDirection.horizontal,
                background: swipeBackground ?? const SizedBox.shrink(),
                secondaryBackground: Container(
                  color: cs.errorContainer,
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.only(right: 24),
                  child: Icon(Icons.delete_outline, color: cs.onErrorContainer),
                ),
                confirmDismiss: (direction) async {
                  if (direction == DismissDirection.startToEnd) {
                    if ((canInstall || canUpdate) &&
                        !appsProvider.areDownloadsRunning()) {
                      settingsProvider.heavyImpact();
                      unawaited(
                        appsProvider
                            .downloadAndInstallLatestApps([
                              appId,
                            ], appNavigatorKey.currentContext)
                            .catchError((e) {
                              final ctx = context.mounted
                                  ? context
                                  : appNavigatorKey.currentContext;
                              if (ctx != null && ctx.mounted) showError(e, ctx);
                              return <String>[];
                            }),
                      );
                    }
                    return false;
                  } else {
                    settingsProvider.lightImpact();
                    return appsProvider.removeAppsWithModal(context, [_app]);
                  }
                },
                child: tileChild,
              );
      },
    );
  }
}

class DownloadProgressTrailing extends StatelessWidget {
  final double progress;
  final int? receivedBytes;
  final int? totalBytes;
  final VoidCallback? onCancel;
  const DownloadProgressTrailing({
    super.key,
    required this.progress,
    this.receivedBytes,
    this.totalBytes,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final installing = progress < 0;
    final label = installing ? tr('installing') : '${progress.toInt()}%';
    final sizeLabel = installing
        ? null
        : formatDownloadSize(receivedBytes, totalBytes);
    final labelStyle =
        Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 11) ??
        const TextStyle(fontSize: 11);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 112,
          child: Semantics(
            label: sizeLabel == null ? label : '$label $sizeLabel',
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadii.xs),
                  child: LinearProgressIndicator(
                    value: installing ? null : progress / 100,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: labelStyle,
                ),
                if (sizeLabel != null)
                  Text(
                    sizeLabel,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: labelStyle,
                  ),
              ],
            ),
          ),
        ),
        if (!installing && onCancel != null)
          DownloadCancelButton(onPressed: onCancel!),
      ],
    );
  }
}

/// A collapsible section header + its app tiles, used when the list is grouped
/// (by category or source). [title] is the already-resolved display label.
class AppListGroupSection extends StatelessWidget {
  final String title;
  final bool expanded;
  final int appCount;
  final VoidCallback onToggle;
  final List<Widget> Function() buildTiles;

  const AppListGroupSection({
    super.key,
    required this.title,
    required this.expanded,
    required this.appCount,
    required this.onToggle,
    required this.buildTiles,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final showItems = expanded && appCount > 0;
    final tiles = showItems ? buildTiles() : const <Widget>[];
    final segmentCount = 1 + tiles.length;

    Widget segment(int i, Color color, Widget child) => ConnectedCard(
      isFirst: i == 0,
      isLast: i == segmentCount - 1,
      color: color,
      child: child,
    );

    return Padding(
      padding: AppPaddings.listOuter,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        // Small gaps so entries read as distinct positional tiles, matching the
        // connected-tile look used for settings.
        spacing: AppSpacings.connectedGap,
        children: [
          segment(
            0,
            colorScheme.surfaceContainerHigh,
            Semantics(
              button: true,
              expanded: expanded,
              label: title,
              child: TvFocusRing(
                shape: RoundedSuperellipseBorder(
                  borderRadius: positionalTileRadius(
                    isFirst: true,
                    isLast: segmentCount == 1,
                  ),
                ),
                child: InkWell(
                  onTap: onToggle,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        AnimatedRotation(
                          turns: expanded ? 0.25 : 0,
                          duration: ExpressiveMotion.short,
                          child: const Icon(Icons.chevron_right_rounded),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Text(appCount.toString()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          ...tiles.asMap().entries.map(
            (e) => segment(e.key + 1, colorScheme.surfaceContainerLow, e.value),
          ),
        ],
      ),
    );
  }
}

class AppsFilter {
  String nameFilter;
  String authorFilter;
  String idFilter;
  bool includeUptodate;
  bool includeNonInstalled;
  Set<String> categoryFilter;
  String sourceFilter;

  AppsFilter({
    this.nameFilter = '',
    this.authorFilter = '',
    this.idFilter = '',
    this.includeUptodate = true,
    this.includeNonInstalled = true,
    this.categoryFilter = const {},
    this.sourceFilter = '',
  });

  Map<String, dynamic> toFormValuesMap() {
    return {
      'appName': nameFilter,
      'author': authorFilter,
      'appId': idFilter,
      'upToDateApps': includeUptodate,
      'nonInstalledApps': includeNonInstalled,
      'sourceFilter': sourceFilter,
    };
  }

  void setFormValuesFromMap(Map<String, dynamic> values) {
    nameFilter = values['appName'] as String? ?? '';
    authorFilter = values['author'] as String? ?? '';
    idFilter = values['appId'] as String? ?? '';
    includeUptodate = values['upToDateApps'] as bool? ?? false;
    includeNonInstalled = values['nonInstalledApps'] as bool? ?? false;
    sourceFilter = values['sourceFilter'] as String? ?? '';
  }

  bool isIdenticalTo(AppsFilter other, SettingsProvider settingsProvider) =>
      authorFilter.trim() == other.authorFilter.trim() &&
      nameFilter.trim() == other.nameFilter.trim() &&
      idFilter.trim() == other.idFilter.trim() &&
      includeUptodate == other.includeUptodate &&
      includeNonInstalled == other.includeNonInstalled &&
      settingsProvider.setEqual(categoryFilter, other.categoryFilter) &&
      sourceFilter.trim() == other.sourceFilter.trim();
}

class AppListBuilder {
  static List<AppInMemory> filter(
    List<AppInMemory> apps,
    AppsFilter filter,
    SettingsProvider settingsProvider,
  ) {
    final nameTokens = filter.nameFilter.isNotEmpty
        ? filter.nameFilter
              .split(' ')
              .where((element) => element.trim().isNotEmpty)
              .toList()
        : const <String>[];
    final authorTokens = filter.authorFilter.isNotEmpty
        ? filter.authorFilter
              .split(' ')
              .where((element) => element.trim().isNotEmpty)
              .toList()
        : const <String>[];

    return apps.where((app) {
      if (app.app.installedVersion == app.app.latestVersion &&
          !(filter.includeUptodate)) {
        return false;
      }
      if (app.app.installedVersion != null &&
          app.app.installedVersion != app.app.latestVersion &&
          !isAppUpdateable(app.app, settingsProvider) &&
          !(filter.includeUptodate)) {
        return false;
      }
      if (app.app.installedVersion == null && !(filter.includeNonInstalled)) {
        return false;
      }
      for (var t in nameTokens) {
        if (!app.name.toLowerCase().contains(t.toLowerCase())) {
          return false;
        }
      }
      for (var t in authorTokens) {
        if (!app.author.toLowerCase().contains(t.toLowerCase())) {
          return false;
        }
      }
      if (filter.idFilter.isNotEmpty) {
        if (!app.app.id.contains(filter.idFilter)) {
          return false;
        }
      }
      if (filter.categoryFilter.isNotEmpty &&
          filter.categoryFilter
              .intersection(app.app.categories.toSet())
              .isEmpty) {
        return false;
      }
      if (filter.sourceFilter.isNotEmpty &&
          app.sourceType != filter.sourceFilter) {
        return false;
      }
      return true;
    }).toList();
  }

  static List<AppInMemory> sort(
    List<AppInMemory> apps,
    SortColumnSettings sortColumn,
    SortOrderSettings sortOrder,
  ) {
    if (sortColumn == SortColumnSettings.added) {
      final list = List<AppInMemory>.from(apps);
      if (sortOrder == SortOrderSettings.descending) {
        return list.reversed.toList();
      }
      return list;
    }

    final isDesc = sortOrder == SortOrderSettings.descending;
    if (sortColumn == SortColumnSettings.releaseDate) {
      // Carry the original index so equal keys keep a stable order (Dart's
      // List.sort is not stable), instead of swapping places between rebuilds.
      final entries =
          apps
              .asMap()
              .entries
              .map(
                (e) =>
                    MapEntry(e.key, MapEntry(e.value.app.releaseDate, e.value)),
              )
              .toList()
            ..sort((a, b) {
              final aDate = a.value.key;
              final bDate = b.value.key;
              int cmp;
              if (aDate == null && bDate == null) {
                cmp = 0;
              } else if (aDate == null) {
                cmp = 1;
              } else if (bDate == null) {
                cmp = -1;
              } else {
                cmp = isDesc ? bDate.compareTo(aDate) : aDate.compareTo(bDate);
              }
              return cmp != 0 ? cmp : a.key.compareTo(b.key);
            });
      apps = entries.map((e) => e.value.value).toList();
    } else {
      String keyFn(AppInMemory a) => switch (sortColumn) {
        SortColumnSettings.authorName => (a.author + a.name).toLowerCase(),
        SortColumnSettings.nameAuthor => (a.name + a.author).toLowerCase(),
        _ => '',
      };
      final entries =
          apps
              .asMap()
              .entries
              .map((e) => MapEntry(e.key, MapEntry(keyFn(e.value), e.value)))
              .toList()
            ..sort((a, b) {
              final cmp = isDesc
                  ? b.value.key.compareTo(a.value.key)
                  : a.value.key.compareTo(b.value.key);
              return cmp != 0 ? cmp : a.key.compareTo(b.key);
            });
      apps = entries.map((e) => e.value.value).toList();
    }
    return apps;
  }

  static List<AppInMemory> reorder(
    List<AppInMemory> apps,
    bool pinUpdates,
    bool buryNonInstalled,
    Set<String> existingUpdates,
  ) {
    if (pinUpdates) {
      final temp = <AppInMemory>[];
      apps = apps.where((sa) {
        if (existingUpdates.contains(sa.app.id)) {
          temp.add(sa);
          return false;
        }
        return true;
      }).toList();
      apps = [...temp, ...apps];
    }

    if (buryNonInstalled) {
      final temp = <AppInMemory>[];
      apps = apps.where((sa) {
        if (sa.app.installedVersion == null) {
          temp.add(sa);
          return false;
        }
        return true;
      }).toList();
      apps = [...apps, ...temp];
    }

    final tempRenamed = <AppInMemory>[];
    final tempPinned = <AppInMemory>[];
    final tempNotPinned = <AppInMemory>[];
    final tempDisabled = <AppInMemory>[];
    for (var a in apps) {
      if (a.app.disabled) {
        tempDisabled.add(a);
      } else if (a.app.hasPendingRepoRename) {
        tempRenamed.add(a);
      } else if (a.app.pinned) {
        tempPinned.add(a);
      } else {
        tempNotPinned.add(a);
      }
    }
    apps = [...tempRenamed, ...tempPinned, ...tempNotPinned, ...tempDisabled];

    return apps;
  }
}

class _VersionLabel extends StatelessWidget {
  static final DateFormat _dateFmt = DateFormat('yyyy-MM-dd');
  final AppInMemory appInMemory;
  final SettingsProvider settingsProvider;
  final double maxWidth;
  final VoidCallback? showChangesFn;

  const _VersionLabel({
    required this.appInMemory,
    required this.settingsProvider,
    required this.maxWidth,
    required this.showChangesFn,
  });

  @override
  Widget build(BuildContext context) {
    final app = appInMemory.app;
    final hasUpdate = !app.disabled && isAppUpdateable(app, settingsProvider);
    final updateColor = hasUpdate
        ? Theme.of(context).colorScheme.primary
        : Theme.of(context).colorScheme.onSurfaceVariant;
    final highlight = settingsProvider.highlightTouchTargets;
    final isDense = settingsProvider.appListDensity == AppListDensity.dense;

    Widget content = Padding(
      padding: isDense
          ? const EdgeInsets.symmetric(horizontal: 4)
          : const EdgeInsets.all(4),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Container(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: DefaultTextStyle.merge(
              style: TextStyle(fontSize: isDense ? 11 : 14),
              child: Directionality(
                // The "old → new" version transition uses an LTR-only arrow
                // glyph; under an RTL Directionality it gets bidi-mirrored
                // and reordered, making it look like a downgrade. Force LTR
                // so it always reads in the intended direction.
                textDirection: isVersionUpdate(app)
                    ? TextDirection.ltr
                    : Directionality.of(context),
                child: Text(
                  installedVersionText(app),
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                    fontStyle: isVersionPseudo(app) ? FontStyle.italic : null,
                    color: updateColor,
                  ),
                ),
              ),
            ),
          ),
          Text(
            changesLabel(app, showChangesFn != null),
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: updateColor,
              fontSize: isDense ? 10 : 13,
              decoration: showChangesFn == null
                  ? TextDecoration.none
                  : TextDecoration.underline,
            ),
          ),
        ],
      ),
    );

    if (showChangesFn != null) {
      if (highlight) {
        content = DecoratedBox(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppRadii.small),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: content,
          ),
        );
      }
      final semanticLabel = [
        installedVersionText(app),
        changesLabel(app, true),
      ].where((part) => part.isNotEmpty).join(' ');
      content = Semantics(
        container: true,
        button: true,
        label: semanticLabel,
        excludeSemantics: true,
        onTap: showChangesFn,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.small),
          onTap: showChangesFn,
          child: content,
        ),
      );
    }

    // Scale down rather than overflow when the row is too short (e.g. the
    // compact/dense app list densities) or the text is large.
    return FittedBox(fit: BoxFit.scaleDown, child: content);
  }

  bool isVersionUpdate(App app) {
    final installed = app.installedVersion;
    final latest = app.latestVersion;
    return installed != null && installed != latest;
  }

  String installedVersionText(App app) {
    if (app.disabled) {
      return tr('disabled');
    }
    final installed = app.installedVersion;
    final latest = app.latestVersion;
    if (isVersionUpdate(app)) {
      return '$installed → $latest';
    }
    return installed ?? tr('notInstalled');
  }

  String changesLabel(App app, bool hasChangeLogFn) {
    return app.releaseDate == null
        ? hasChangeLogFn
              ? tr('changes')
              : ''
        : _dateFmt.format(app.releaseDate!.toLocal());
  }
}
