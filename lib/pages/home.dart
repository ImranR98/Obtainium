import 'dart:async';
import 'dart:convert';

import 'package:app_links/app_links.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/dcl_warning_dialog.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/root_installer.dart';
import 'package:obtainium/installers/shizuku_installer.dart';
import 'package:obtainium/pages/app.dart';
import 'package:obtainium/pages/apps.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/utils/deep_link_actions.dart';
import 'package:obtainium/utils/nav_helper.dart';
import 'package:obtainium/main.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:shizuku_apk_installer/shizuku_apk_installer.dart'
    hide InstallerMode;

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final SourceProvider sourceProvider;
  late final SettingsProvider settingsProvider;
  late final AppsProvider appsProvider;

  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;

  bool _providersInitialized = false;

  final GlobalKey<AppsPageState> appsPageKey = GlobalKey<AppsPageState>();
  String? selectedAppId;
  bool appsSelecting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_providersInitialized) {
      sourceProvider = context.read<SourceProvider>();
      settingsProvider = context.read<SettingsProvider>();
      appsProvider = context.read<AppsProvider>();
      _providersInitialized = true;
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await showWelcomeDialogs();
      if (!mounted) return;
      unawaited(initDeepLinks());
    });
  }

  void selectApp(String appId) {
    selectedAppId = appId;
    setState(() {});
  }

  void clearSelectedApp() {
    selectedAppId = null;
    setState(() {});
  }

  void setAppsSelecting(bool has) {
    appsSelecting = has;
    setState(() {});
  }

  Future<bool> waitUntil(
    bool Function() condition, {
    Duration interval = const Duration(milliseconds: 50),
    int maxAttempts = 100,
  }) async {
    var attempts = 0;
    while (!condition()) {
      if (++attempts > maxAttempts) return false;
      await Future.delayed(interval);
    }
    return true;
  }

  void pushAddApp({String? initialUrl}) {
    NavHelper.pushAddAppPage(context, initialUrl: initialUrl);
  }

  void pushSettings() {
    NavHelper.pushSettingsPage(context);
  }

  Future<void> showWelcomeDialogs() async {
    final sp = settingsProvider;
    await sp.initializeSettings();
    if (!mounted) return;
    if (!sp.welcomeShown) {
      await _showAcknowledgedDialog(
        isAcknowledged: () => sp.welcomeShown,
        markAcknowledged: () => sp.welcomeShown = true,
        title: Text(tr('welcome')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacings.sectionGap,
          children: [
            Text(tr('documentationLinksNote')),
            const LinkText(
              text: 'https://github.com/ImranR98/Obtainium/blob/main/README.md',
              url: 'https://github.com/ImranR98/Obtainium/blob/main/README.md',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      );
    }
    if (!mounted) return;
    if (!sp.googleVerificationWarningShown) {
      await _showAcknowledgedDialog(
        isAcknowledged: () => sp.googleVerificationWarningShown,
        markAcknowledged: () => sp.googleVerificationWarningShown = true,
        title: Text(tr('note')),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: AppSpacings.sectionGap,
          children: [
            Text(tr('googleVerificationWarningP1')),
            LinkText(
              text: tr('googleVerificationWarningP2'),
              url: 'https://keepandroidopen.org/',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            Text(tr('googleVerificationWarningP3')),
          ],
        ),
      );
    }
    if (!mounted) return;
    if (sp.memoryDclRestricted &&
        sp.useAndroidCertStore &&
        !sp.dclWarningShown) {
      await showDialog(
        context: context,
        builder: (_) => DclWarningDialog(
          autofocus: sp.isTV,
          onOpenSettings: () => unawaited(openAppSettings()),
        ),
      );
      if (!sp.dclWarningShown) sp.dclWarningShown = true;
    }
  }

  /// Shows a single-OK dialog and marks it as acknowledged even when it is
  /// dismissed via the barrier or back button, so it doesn't reappear on every
  /// launch.
  Future<void> _showAcknowledgedDialog({
    required bool Function() isAcknowledged,
    required VoidCallback markAcknowledged,
    required Widget title,
    required Widget content,
    bool scrollable = false,
  }) async {
    await showDialog(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          title: title,
          scrollable: scrollable,
          content: content,
          actions: [
            FilledButton.tonal(
              autofocus: settingsProvider.isTV,
              onPressed: () {
                Navigator.of(context).pop(null);
              },
              child: Text(tr('ok')),
            ),
          ],
        );
      },
    );
    if (!isAcknowledged()) markAcknowledged();
  }

  Future<void> initDeepLinks() async {
    _appLinks = AppLinks();

    Future<void> goToAddApp(String data) async {
      if (context.mounted) pushAddApp(initialUrl: data);
    }

    Future<void> goToExistingApp(String appId) async {
      await waitUntil(
        () => appsPageKey.currentState != null,
        interval: const Duration(milliseconds: 100),
        maxAttempts: 50,
      );
      appsPageKey.currentState?.openAppById(appId);
    }

    Future<void> maybeExit(Uri uri, {required bool confirmed}) async {
      if (deepLinkShouldExit(uri, confirmed: confirmed) && mounted) {
        await Future.delayed(const Duration(milliseconds: 500));
        if (mounted) {
          await SystemNavigator.pop();
        }
      }
    }

    Future<void> handleUpdateLink(
      Uri uri,
      DeepLinkUpdateRequest request, {
      required bool confirmed,
    }) async {
      final notificationsProvider = context.read<NotificationsProvider>();

      await waitUntil(
        () => !appsProvider.loadingApps,
        interval: const Duration(milliseconds: 10),
        maxAttempts: 500,
      );

      Future<List<String>> filterSilent(List<String> ids) async {
        if (!request.silentOnly) return ids;
        final results = await Future.wait(
          ids.map((id) async {
            final appInMem = appsProvider.apps[id];
            if (appInMem == null) return null;
            final silent = await appsProvider.canInstallSilentlyInBackground(
              appInMem.app,
            );
            if (!silent) {
              AppLogger.warn(
                'Skipping ${appInMem.app.name}: cannot install silently',
              );
            }
            return silent ? id : null;
          }),
        );
        return results.whereType<String>().toList();
      }

      List<App> updates;
      try {
        updates = request.hasSpecificIds
            ? await appsProvider.checkUpdates(
                specificIds: request.specificIds,
                forceAll: request.forceAll,
              )
            : await appsProvider.checkUpdates(forceAll: request.forceAll);
      } on CheckUpdatesException catch (e) {
        AppLogger.error(e, message: 'Deep-link update check failed');
        updates = e.updates;
      } catch (e) {
        AppLogger.error(e, message: 'Deep-link update check failed');
        updates = <App>[];
      }

      final pendingIds = resolveDeepLinkInstallIds(
        pendingInstalledIds: appsProvider.findAppIdsWithPendingUpdates(
          installedOnly: true,
        ),
        specificIds: request.hasSpecificIds ? request.specificIds : null,
      );

      final availableCount = request.autoInstall
          ? pendingIds.length
          : updates.length;
      if (mounted) {
        showMessage(
          availableCount > 0
              ? '${tr('updatesAvailable')}: $availableCount'
              : tr('noNewUpdates'),
          context,
        );
      }

      if (request.autoInstall) {
        final ids = await filterSilent(pendingIds);
        if (ids.isNotEmpty) {
          await appsProvider
              .downloadAndInstallLatestApps(
                ids,
                appNavigatorKey.currentContext,
                notificationsProvider: notificationsProvider,
              )
              .catchError((e) {
                AppLogger.error(e, message: 'Deep-link install failed');
                return <String>[];
              });
        }
      }

      await maybeExit(uri, confirmed: confirmed);
    }

    Future<void> handleSettingsLink(
      Uri uri,
      DeepLinkSettingsRequest request,
    ) async {
      switch (request.section) {
        case DeepLinkSettingsSection.installer:
          final mode = request.installerMode!;
          if (mode == InstallerMode.shizuku) {
            await ShizukuApkInstaller().setInstallerMode(
              ShizukuInstaller.modeForSetting(
                settingsProvider.shizukuInstallerMode,
              ),
            );
            final resCode = await ShizukuApkInstaller().checkPermission();
            if (!(resCode?.startsWith('granted') ?? false)) {
              final errorText = switch (resCode) {
                'services_not_found' => tr('shizukuBinderNotFound'),
                'old_shizuku' => tr('shizukuOld'),
                'old_android_with_adb' => tr('shizukuOldAndroidWithADB'),
                'denied' => tr('cancelled'),
                _ => tr('unexpectedError'),
              };
              throw ObtainiumError(errorText);
            }
          } else if (mode == InstallerMode.root) {
            final rootGranted = await RootInstaller(
              settingsProvider,
            ).checkPermission();
            if (!rootGranted) {
              throw ObtainiumError(tr('rootNotGranted'));
            }
          }
          settingsProvider.installerMode = mode.name;
          if (mounted) {
            showMessage('${tr('installMethod')}: ${mode.name}', context);
          }
        case DeepLinkSettingsSection.background:
          if (request.enableBackgroundUpdates != null) {
            settingsProvider.enableBackgroundUpdates =
                request.enableBackgroundUpdates!;
          }
          if (request.bgGuardOnWiFi != null) {
            settingsProvider.bgGuardOnWiFi = request.bgGuardOnWiFi!;
          }
          if (request.bgGuardWhileCharging != null) {
            settingsProvider.bgGuardWhileCharging =
                request.bgGuardWhileCharging!;
          }
          if (mounted) {
            showMessage('${tr('settings')}: ${tr('ok')}', context);
          }
        case DeepLinkSettingsSection.updates:
          if (request.updateInterval != null) {
            settingsProvider.updateInterval = request.updateInterval!;
          }
          if (request.checkOnStart != null) {
            settingsProvider.checkOnStart = request.checkOnStart!;
          }
          if (request.parallelDownloads != null) {
            settingsProvider.parallelDownloads = request.parallelDownloads!;
          }
          if (mounted) {
            showMessage('${tr('settings')}: ${tr('ok')}', context);
          }
      }
      await maybeExit(uri, confirmed: true);
    }

    String formatSummaryLine(DeepLinkSummaryLine line) {
      final label = tr(line.labelKey);
      if (line.valueKey != null) {
        return '$label: ${tr(line.valueKey!)}';
      }
      if (line.pluralMinutes != null) {
        return '$label: ${plural('minute', line.pluralMinutes!)}';
      }
      if (line.valueText != null) {
        return '$label: ${line.valueText}';
      }
      return label;
    }

    Future<bool> confirmLinkChange(
      Uri uri, {
      required List<DeepLinkSummaryLine> summaryLines,
    }) async {
      final change = deepLinkChange(uri);
      if (change == null || settingsProvider.runLinkActionsWithoutAsking) {
        return true;
      }
      if (!mounted) return false;
      final result = await showDialog<Map<String, dynamic>?>(
        context: context,
        builder: (BuildContext ctx) {
          return GeneratedFormModal(
            title: tr('confirmLinkAction'),
            message: tr(
              change == DeepLinkChange.settings
                  ? 'confirmLinkActionSettings'
                  : 'confirmLinkActionInstall',
            ),
            items: const [],
            additionalWidgets: [
              ...summaryLines.map(
                (line) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text('• ${formatSummaryLine(line)}'),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                uri.toString(),
                style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                  fontFamily: 'monospace',
                  color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          );
        },
      );
      if (result == null) {
        AppLogger.info('Deep-link action declined: ${uri.host}${uri.path}');
      }
      return result != null;
    }

    Future<void> interpretLink(Uri uri) async {
      final action = uri.host;
      final data =
          uri.queryParameters['url'] ??
          (uri.path.length > 1
              ? Uri.decodeComponent(uri.path.substring(1))
              : '');
      try {
        if (action == 'add') {
          final AppsProvider ap = appsProvider;
          await waitUntil(
            () => !ap.loadingApps,
            interval: const Duration(milliseconds: 10),
            maxAttempts: 500,
          );

          String? standardizedUrl;
          try {
            standardizedUrl = sourceProvider
                .getSource(data)
                .standardizeUrl(data);
          } catch (_) {
            standardizedUrl = null;
          }

          final AppInMemory? existingApp = ap.apps.values
              .where(
                (AppInMemory a) =>
                    a.app.url == standardizedUrl || a.app.url == data,
              )
              .firstOrNull;

          if (existingApp != null) {
            await goToExistingApp(existingApp.app.id);
          } else {
            await goToAddApp(data);
          }
        } else if (action == 'app' || action == 'apps') {
          // confirm=true only works when the intent came from a trusted caller
          // (adb shell / system), marked by confirmedBy=system in MainActivity.kt
          final autoConfirm =
              uri.queryParameters['confirm'] == 'true' &&
              uri.queryParameters['confirmedBy'] == 'system';
          final importHeadless =
              uri.queryParameters['headless'] == 'true' ||
              uri.queryParameters['exit'] == 'true';

          if (!context.mounted) return;
          final ap = appsProvider;
          await waitUntil(
            () => !ap.loadingApps,
            interval: const Duration(milliseconds: 10),
            maxAttempts: 500,
          );
          dynamic parsedData;
          try {
            parsedData = jsonDecode(data);
          } catch (e) {
            AppLogger.error(e, message: 'Failed to decode deep-link JSON');
            throw ObtainiumError(tr('invalidInput'));
          }
          final importPayload = jsonEncode(<String, dynamic>{
            'apps': action == 'app' ? <dynamic>[parsedData] : parsedData,
          });
          final conflictCount = ap
              .appIdsInImportJSON(importPayload)
              .where((id) => ap.apps.containsKey(id))
              .length;
          if (!mounted) return;
          if (!autoConfirm) {
            if (await showDialog(
                  context: context,
                  builder: (BuildContext ctx) {
                    return GeneratedFormModal(
                      title: tr(
                        'importX',
                        args: [
                          (action == 'app' ? tr('app') : tr('appsString'))
                              .toLowerCase(),
                        ],
                      ),
                      items: const [],
                      additionalWidgets: [
                        if (conflictCount > 0)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(
                              tr(
                                'importOverwriteWarning',
                                args: [conflictCount.toString()],
                              ),
                              style: TextStyle(
                                color: Theme.of(ctx).colorScheme.error,
                              ),
                            ),
                          ),
                        ExpansionTile(
                          title: Text(tr('rawJson')),
                          children: [
                            Text(
                              data,
                              style: const TextStyle(fontFamily: 'monospace'),
                            ),
                          ],
                        ),
                      ],
                    );
                  },
                ) ==
                null) {
              return;
            }
          }
          if (!context.mounted) return;
          final result = await ap.import(importPayload);
          if (mounted) {
            showMessage(
              tr(
                'importedX',
                args: [plural('apps', result.key.length).toLowerCase()],
              ),
              context,
            );
          }
          if (importHeadless) {
            await maybeExit(uri, confirmed: true);
          }
        } else if (action == 'open') {
          final targetId = uri.queryParameters['id'];
          final AppsProvider ap = appsProvider;
          await waitUntil(
            () => !ap.loadingApps,
            interval: const Duration(milliseconds: 10),
            maxAttempts: 500,
          );
          if (targetId == null || !ap.apps.containsKey(targetId)) {
            throw ObtainiumError(tr('appNotFound'));
          }
          await goToExistingApp(targetId);
        } else if (action == 'refresh') {
          final targetId = uri.queryParameters['id'];
          await appsProvider.checkUpdates(
            forceAll: targetId == null,
            specificIds: targetId != null ? [targetId] : null,
          );
        } else if (action == 'update') {
          final request = parseDeepLinkUpdate(uri);
          final needsConfirm = deepLinkChange(uri) != null;
          if (needsConfirm) {
            final summary = buildDeepLinkUpdateSummary(uri, request);
            if (!await confirmLinkChange(uri, summaryLines: summary)) return;
          }
          await handleUpdateLink(uri, request, confirmed: needsConfirm);
        } else if (action == 'settings') {
          final request = parseDeepLinkSettings(uri);
          final summary = buildDeepLinkSettingsSummary(uri, request);
          if (await confirmLinkChange(uri, summaryLines: summary)) {
            await handleSettingsLink(uri, request);
          }
        } else {
          throw ObtainiumError(tr('unknown'));
        }
      } on DeepLinkParseException catch (e) {
        AppLogger.warn(e.message);
        if (mounted) {
          showError(
            ObtainiumError(
              tr(
                e.kind == DeepLinkParseErrorKind.unknown
                    ? 'unknown'
                    : 'invalidInput',
              ),
            ),
            context,
          );
        }
      } catch (e) {
        if (mounted) {
          showError(e, context);
        }
      }
    }

    final initialLink = await _appLinks.getInitialLink();
    if (initialLink != null) {
      await interpretLink(initialLink);
    }

    if (!mounted) return;
    var dedupeInitial = initialLink != null;
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) async {
      if (dedupeInitial) {
        dedupeInitial = false;
        if (uri == initialLink) {
          return;
        }
      }
      await interpretLink(uri);
    });
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settingsProvider = context.watch<SettingsProvider>();
    final isTV = context.select<SettingsProvider, bool>((p) => p.isTV);

    final layoutWidth = MediaQuery.sizeOf(context).width;
    final useLargeScreen = isTV || layoutWidth >= 840;
    final useTwoPane = useLargeScreen && !settingsProvider.alwaysUsePhoneLayout;

    final detailPane =
        selectedAppId != null &&
            context.select<AppsProvider, bool>(
              (p) => p.apps.containsKey(selectedAppId),
            )
        ? AppPage(
            key: ValueKey(selectedAppId),
            appId: selectedAppId!,
            onClose: () => clearSelectedApp(),
          )
        : EmptyState(
            icon: Icons.touch_app_outlined,
            message: tr('selectAppForDetails'),
          );

    final appsPage = AppsPage(
      key: appsPageKey,
      onAppSelected: useTwoPane ? selectApp : null,
      selectedAppId: selectedAppId,
      onSelectionChanged: setAppsSelecting,
    );

    void onAddPressed() {
      settingsProvider.selectionClick();
      pushAddApp();
    }

    void onActionsPressed() {
      settingsProvider.selectionClick();
      appsPageKey.currentState?.showSelectedAppActions();
    }

    // Use the same extended (icon + label) FABs on every layout, so the
    // tablet/two-pane UI matches mobile.
    final actionsFab = TvFocusRing(
      borderRadius: AppRadii.medium,
      shape: const StadiumBorder(),
      child: FloatingActionButton.extended(
        heroTag: null,
        onPressed: onActionsPressed,
        tooltip: plural('action', 2),
        icon: const Icon(Icons.more_vert),
        label: Text(plural('action', 2)),
      ),
    );
    final createFabExtended = FloatingActionButton.extended(
      heroTag: null,
      onPressed: onAddPressed,
      tooltip: tr('addApp'),
      icon: const Icon(Icons.add),
      label: Text(tr('add')),
    );

    final loadingApps = context.select<AppsProvider, bool>(
      (p) => p.loadingApps,
    );

    // On TV the add-app and actions affordances live in the list itself (a
    // FAB would overlap the tiles and is awkward to reach with a remote).
    final Widget? fab = isTV
        ? null
        : appsSelecting
        ? actionsFab
        : (loadingApps ? null : createFabExtended);

    final Widget content;
    if (useTwoPane) {
      // Host the FAB in a nested Scaffold around the first pane so it aligns
      // with the app list instead of floating over the detail pane.
      // TVs give the list the larger share: it is the primary navigation
      // surface and the detail pane only ever shows one app.
      content = Row(
        children: [
          Expanded(
            flex: isTV ? 3 : 2,
            child: Scaffold(
              backgroundColor: Colors.transparent,
              body: appsPage,
              floatingActionButton: fab,
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(flex: isTV ? 2 : 3, child: detailPane),
        ],
      );
    } else {
      content = appsPage;
    }

    return PopScope(
      canPop: selectedAppId == null,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        // The first BACK while editing dismisses the keyboard only.
        if (isEditingTextField()) return;
        clearSelectedApp();
      },
      child: Scaffold(
        backgroundColor: Theme.of(context).colorScheme.surface,
        body: useTwoPane
            ? content
            : Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: content,
                ),
              ),
        floatingActionButton: useTwoPane ? null : fab,
      ),
    );
  }
}
