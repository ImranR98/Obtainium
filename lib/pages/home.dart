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

    Future<void> maybeExit(Uri uri, {bool defaultHeadless = false}) async {
      final headlessParam = uri.queryParameters['headless'];
      final exitParam = uri.queryParameters['exit'];
      final headless =
          headlessParam == 'true' ||
          exitParam == 'true' ||
          (defaultHeadless && headlessParam != 'false' && exitParam != 'false');
      if (headless && mounted) {
        await Future.delayed(const Duration(milliseconds: 500));
        if (mounted) {
          await SystemNavigator.pop();
        }
      }
    }

    Future<void> handleUpdateLink(Uri uri) async {
      final notificationsProvider = context.read<NotificationsProvider>();
      final isAll = deepLinkIsUpdateAll(uri);
      final forceAll = uri.queryParameters['forceAll'] != 'false';
      final autoInstall = deepLinkAutoInstall(uri);
      final silentOnly =
          uri.queryParameters['silentOnly'] == 'true' ||
          uri.queryParameters['silent'] == 'true';
      final specificIds = uri.queryParameters['appId']
          ?.split(',')
          .where((s) => s.isNotEmpty)
          .toList();

      await waitUntil(
        () => !appsProvider.loadingApps,
        interval: const Duration(milliseconds: 10),
        maxAttempts: 500,
      );

      Future<List<String>> filterSilent(List<String> ids) async {
        if (!silentOnly) return ids;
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

      final bool hasSpecificIds =
          !isAll && specificIds != null && specificIds.isNotEmpty;

      final updates = hasSpecificIds
          ? await appsProvider
                .checkUpdates(specificIds: specificIds, forceAll: forceAll)
                .catchError((e) {
                  AppLogger.error(e, message: 'Deep-link update check failed');
                  return <App>[];
                })
          : await appsProvider.checkUpdates(forceAll: forceAll).catchError((e) {
              AppLogger.error(e, message: 'Deep-link update check failed');
              return <App>[];
            });

      if (autoInstall) {
        var ids = hasSpecificIds
            ? updates.map((a) => a.id).toList()
            : appsProvider.findAppIdsWithPendingUpdates(installedOnly: true);
        ids = await filterSilent(ids);
        if (ids.isNotEmpty) {
          unawaited(
            appsProvider
                .downloadAndInstallLatestApps(
                  ids,
                  appNavigatorKey.currentContext,
                  notificationsProvider: notificationsProvider,
                )
                .catchError((e) {
                  AppLogger.error(e, message: 'Deep-link install failed');
                  return <String>[];
                }),
          );
        }
      }

      if (mounted) {
        showMessage(
          updates.isNotEmpty
              ? '${tr('updatesAvailable')}: ${updates.length}'
              : tr('noNewUpdates'),
          context,
        );
      }

      await maybeExit(uri, defaultHeadless: isAll);
    }

    Future<void> handleSettingsLink(Uri uri) async {
      final path = uri.path.toLowerCase();
      final segments = path.split('/').where((s) => s.isNotEmpty).toList();
      if (segments.isEmpty) {
        throw ObtainiumError(tr('unknown'));
      }
      final setting = segments[0];

      if (setting == 'installer' || setting == 'installmethod') {
        final mode = uri.queryParameters['mode'];
        if (mode != null && InstallerMode.values.any((m) => m.name == mode)) {
          settingsProvider.installerMode = mode;
          if (mounted) {
            showMessage('${tr('installMethod')}: $mode', context);
          }
        } else {
          throw ObtainiumError(tr('invalidInput'));
        }
      } else if (setting == 'background') {
        final enabled = uri.queryParameters['enabled'];
        final bgGuardOnWiFiParam = uri.queryParameters['bgGuardOnWiFi'];
        final bgGuardWhileChargingParam =
            uri.queryParameters['bgGuardWhileCharging'];
        final wifiOnly = uri.queryParameters['wifiOnly'];
        final chargingOnly = uri.queryParameters['chargingOnly'];
        if (enabled != null) {
          settingsProvider.enableBackgroundUpdates = enabled == 'true';
        }

        // bgGuardOnWiFi / bgGuardWhileCharging take BgGuardMode names.
        // Legacy wifiOnly / chargingOnly booleans are still accepted;
        // the new params take precedence when both are given.
        BgGuardMode? parseBgGuardMode(String? value, String paramName) {
          if (value == null) return null;
          if (BgGuardMode.values.any((m) => m.name == value)) {
            return BgGuardMode.values.byName(value);
          }
          AppLogger.warn('Ignoring unknown $paramName value: $value');
          return null;
        }

        BgGuardMode? parseLegacyBgGuardBool(String? value, String paramName) {
          if (value == null) return null;
          if (value == 'true') return BgGuardMode.checksOnly;
          if (value == 'false') return BgGuardMode.checksAndUpdates;
          AppLogger.warn('Ignoring unknown $paramName value: $value');
          return null;
        }

        final wifiMode =
            parseBgGuardMode(bgGuardOnWiFiParam, 'bgGuardOnWiFi') ??
            (bgGuardOnWiFiParam != null
                ? null
                : parseLegacyBgGuardBool(wifiOnly, 'wifiOnly'));
        if (wifiMode != null) {
          settingsProvider.bgGuardOnWiFi = wifiMode;
        }

        final chargingMode =
            parseBgGuardMode(
              bgGuardWhileChargingParam,
              'bgGuardWhileCharging',
            ) ??
            (bgGuardWhileChargingParam != null
                ? null
                : parseLegacyBgGuardBool(chargingOnly, 'chargingOnly'));
        if (chargingMode != null) {
          settingsProvider.bgGuardWhileCharging = chargingMode;
        }
        if (mounted) {
          showMessage('${tr('settings')}: ${tr('ok')}', context);
        }
      } else if (setting == 'updates') {
        final interval = uri.queryParameters['interval'];
        final checkOnStart = uri.queryParameters['checkOnStart'];
        final parallel = uri.queryParameters['parallel'];
        if (interval != null) {
          settingsProvider.updateInterval = int.tryParse(interval) ?? 360;
        }
        if (checkOnStart != null) {
          settingsProvider.checkOnStart = checkOnStart == 'true';
        }
        if (parallel != null) {
          settingsProvider.parallelDownloads = parallel == 'true';
        }
        if (mounted) {
          showMessage('${tr('settings')}: ${tr('ok')}', context);
        }
      } else {
        throw ObtainiumError(tr('unknown'));
      }
      await maybeExit(uri);
    }

    Future<bool> confirmLinkChange(Uri uri) async {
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
              Text(
                uri.toString(),
                style: const TextStyle(fontFamily: 'monospace'),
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
              ) !=
              null) {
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
          if (await confirmLinkChange(uri)) await handleUpdateLink(uri);
        } else if (action == 'settings') {
          if (await confirmLinkChange(uri)) await handleSettingsLink(uri);
        } else {
          throw ObtainiumError(tr('unknown'));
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
