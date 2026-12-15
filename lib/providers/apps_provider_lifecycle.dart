import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:android_intent_plus/android_intent.dart';
import 'package:android_package_manager/android_package_manager.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/providers/apk_info_bridge.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/app_sources/html.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/utils/color_utils.dart';
import 'package:obtainium/providers/app_json_migration.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/app_id_utils.dart';
import 'package:path_provider/path_provider.dart';

/// App persistence (load/save/remove), icons, and version-detection helpers.
const _corruptFileSuffix = '.corrupt';

/// Makes temporary save files unique even when concurrent [saveApps] calls
/// target the same app.
int _saveTempCounter = 0;

/// Whether a cached app icon can be reused instead of re-reading it from the
/// platform.
///
/// An app's icon is packaged in its APK, so it can only change when the app is
/// updated. The cache is therefore only stale when the installed package's
/// [PackageInfo.lastUpdateTime] is newer than the cache file (or when
/// [ignoreCache] forces a refresh), keeping the relatively expensive
/// `getAppIcon` platform call off the hot path.
bool isIconCacheUsable({
  required bool cacheExists,
  required DateTime? cacheModified,
  int? packageLastUpdateTime,
  bool ignoreCache = false,
}) {
  if (ignoreCache || !cacheExists) {
    return false;
  }
  if (packageLastUpdateTime == null || cacheModified == null) {
    return true;
  }
  return cacheModified.millisecondsSinceEpoch >= packageLastUpdateTime;
}

Future<Uint8List?> loadAppIconSafely(
  Future<Uint8List?> Function()? load, {
  Uint8List? fallback,
}) async {
  if (load == null) return fallback;
  try {
    return await load();
  } catch (e) {
    AppLogger.warn('Failed to load app icon: $e', error: e);
    return fallback;
  }
}

Future<Uint8List?> readCachedAppIconSafely(File file) async {
  try {
    return await file.readAsBytes();
  } catch (e) {
    AppLogger.warn('Failed to read cached app icon: $e', error: e);
    return null;
  }
}

Future<void> writeCachedAppIconSafely(File file, Uint8List bytes) async {
  try {
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  } catch (e) {
    AppLogger.warn('Failed to write cached app icon: $e', error: e);
  }
}

/// Uses [bulk] when it contains [key], otherwise confirms with [lookup].
///
/// The bulk package list can be incomplete (for example when the platform
/// transaction is truncated), so a missing entry alone is not proof that an
/// app was uninstalled. A per-app lookup distinguishes the two cases.
Future<T?> resolveBulkOrLookup<T>(
  String key,
  Map<String, T> bulk, {
  required Future<T?> Function(String key) lookup,
}) async => bulk[key] ?? await lookup(key);

/// Whether load-time reconciliation should clear a recorded installed version.
///
/// A background load must not erase an explicit "Mark as updated" when the
/// package list is temporarily incomplete; the foreground load can confirm an
/// actual uninstall.
bool shouldClearInstalledVersion({
  required bool installedInfoMissing,
  required bool trackOnly,
  required bool isBackground,
  required bool versionDetectionIsStandard,
  required String? installedVersion,
  required String latestVersion,
}) {
  if (!installedInfoMissing || installedVersion == null || trackOnly) {
    return false;
  }
  if (isBackground &&
      !versionDetectionIsStandard &&
      installedVersion == latestVersion) {
    return false;
  }
  return true;
}

extension AppsProviderLifecycle on AppsProvider {
  bool _getNaiveStandardVersionDetection(App app, {AppSource? source}) {
    final resolved =
        source ??
        SourceProvider().getSource(app.url, overrideSource: app.overrideSource);
    return app.settings.getBool('naiveStandardVersionDetection') ||
        resolved.naiveStandardVersionDetection;
  }

  Future<Directory> getAppsDir() async {
    final cached = cachedAppsDir;
    if (cached != null && cached.existsSync()) return cached;
    // The cached directory can disappear at runtime (external storage
    // remounted after a system update, storage cleanup). Drop the stale
    // reference and re-create it instead of renaming into a missing path.
    cachedAppsDir = null;
    final Directory appsDir = Directory(
      '${(await getAppStorageDir()).path}/app_data',
    );
    try {
      if (!appsDir.existsSync()) {
        appsDir.createSync(recursive: true);
      }
    } catch (_) {
      final fallbackDir = Directory(
        '${(await getApplicationDocumentsDirectory()).path}/app_data',
      );
      if (!fallbackDir.existsSync()) {
        fallbackDir.createSync(recursive: true);
      }
      return cachedAppsDir = fallbackDir;
    }
    return cachedAppsDir = appsDir;
  }

  /// Writes [app]'s JSON file, re-resolving the apps directory and retrying
  /// once if the filesystem reports a missing path. Without the retry, a
  /// directory that vanished between the existence check and the rename makes
  /// saves/imports fail with a user-visible PathNotFoundException. See #2860.
  Future<void> _writeAppJson(App app) async {
    if (!isValidAppId(app.id)) {
      AppLogger.warn('Refusing to write app JSON with unsafe ID: ${app.id}');
      throw ObtainiumError(tr('invalidInput'));
    }
    Future<void> attempt() async {
      final String filePath = '${(await getAppsDir()).path}/${app.id}.json';
      // Unique temp path: two concurrent saves of the same app must not
      // interleave writes or race each other's rename. #2089
      final String tmpPath =
          '$filePath.${DateTime.now().microsecondsSinceEpoch}-${_saveTempCounter++}.tmp';
      await File(tmpPath).writeAsString(jsonEncode(app.toJson()), flush: true);
      await File(tmpPath).rename(filePath);
    }

    try {
      await attempt();
    } on FileSystemException {
      cachedAppsDir = null;
      await attempt();
    }
  }

  bool isVersionDetectionPossible(AppInMemory? app) {
    if (app?.app == null) {
      return false;
    }
    final source = SourceProvider().getSource(
      app!.app.url,
      overrideSource: app.app.overrideSource,
    );
    final plan = resolveVersionPlan(
      source.versionCapabilities,
      app.app.additionalSettings,
    );
    if (!plan.matchingAvailable) {
      return false;
    }
    final latestIsPseudo = persistedVersionIsPseudo(app.app.settings);
    final extractionPending =
        latestIsPseudo == null && plan.source == VersionSource.apk;
    final bool isHTMLWithNoVersionDetection =
        source is HTML &&
        plan.source != VersionSource.regex &&
        latestIsPseudo != false &&
        !extractionPending;
    return versionDetectionPossible(
      trackOnly: app.app.settings.getBool('trackOnly'),
      releaseDateAsVersion: plan.source == VersionSource.releaseDate,
      isHtmlWithNoVersionDetection: isHTMLWithNoVersionDetection,
      versionDetectionDisallowed: source.versionDetectionDisallowed,
      realInstalledVersion: realInstalledVersionOf(app.app, app.installedInfo),
      trackedVersion: app.app.installedVersion,
      latestVersion: app.app.latestVersion,
      naiveStandardVersionDetection: _getNaiveStandardVersionDetection(
        app.app,
        source: source,
      ),
    );
  }

  /// Reconciles reported vs. real installed/latest versions for [app].
  /// Returns the modified app if any corrections were made, or null.
  App? reconcileInstallStatus(App app, PackageInfo? installedInfo) {
    var modded = false;
    final trackOnly = app.settings.getBool('trackOnly');
    final source = SourceProvider().getSource(
      app.url,
      overrideSource: app.overrideSource,
    );
    final plan = resolveVersionPlan(
      source.versionCapabilities,
      app.additionalSettings,
    );
    final versionDetectionIsStandard =
        plan.matchingAvailable && installedVersionMatchingEnabled(app.settings);
    final naiveStandardVersionDetection = _getNaiveStandardVersionDetection(
      app,
    );
    final String? realInstalledVersion = realInstalledVersionOf(
      app,
      installedInfo,
    );
    // 1. Compare reported vs. real installed versions where one is null.
    if (shouldClearInstalledVersion(
      installedInfoMissing: installedInfo == null,
      trackOnly: trackOnly,
      isBackground: isBg,
      versionDetectionIsStandard: versionDetectionIsStandard,
      installedVersion: app.installedVersion,
      latestVersion: app.latestVersion,
    )) {
      app = app.copyWith(installedVersion: null);
      modded = true;
    } else if (realInstalledVersion != null && app.installedVersion == null) {
      app = app.copyWith(installedVersion: realInstalledVersion);
      modded = true;
    }
    // 1.5-3. Collapse purely cosmetic version-format differences and reconcile
    // the reported version against the real on-device and latest versions.
    final correctedInstalledVersion = reconcileTrackedVersion(
      trackedVersion: app.installedVersion,
      realInstalledVersion: realInstalledVersion,
      latestVersion: app.latestVersion,
      versionDetectionIsStandard: versionDetectionIsStandard,
      naiveStandardVersionDetection: naiveStandardVersionDetection,
    );
    if (correctedInstalledVersion != null &&
        correctedInstalledVersion != app.installedVersion) {
      app = app.copyWith(installedVersion: correctedInstalledVersion);
      modded = true;
    }
    // 4. Disable version detection if versions are not standardizable.
    if (installedInfo != null &&
        plan.matchingAvailable &&
        versionDetectionIsStandard &&
        !isVersionDetectionPossible(
          AppInMemory(app, null, installedInfo, null),
        )) {
      app = autoDisableVersionDetection(app);
      AppLogger.info('Could not reconcile version formats for: ${app.id}');
      modded = true;
    }

    return modded ? app : null;
  }

  Future<void> loadApps({String? singleId}) async {
    await waitForAppsToLoad();
    appsLoadingCompleter = Completer<void>();
    loadingApps = true;
    notify();
    try {
      final sp = SourceProvider();
      final List<List<String>> errors = [];
      final installedAppsData = await getAllInstalledInfo();
      final Map<String, PackageInfo> installedAppsMap = {
        for (var i in installedAppsData)
          if (i.packageName != null) i.packageName!: i,
      };
      final List<String> removedAppIds = [];
      final List<App> correctedApps = [];
      await Future.wait(
        // TODO: Replace listSync() with async list().toList()
        (await getAppsDir()) // Parse Apps from JSON
            .listSync()
            .map((item) async {
              App? app;
              if (item.path.toLowerCase().endsWith('.json') &&
                  (singleId == null ||
                      item.path.split('/').last.toLowerCase() ==
                          '${singleId.toLowerCase()}.json')) {
                try {
                  app = appFromStoredJson(
                    jsonDecode(await File(item.path).readAsString()),
                  );
                } catch (err) {
                  if (err is FormatException) {
                    // Genuinely corrupt JSON: set it aside so it stops failing.
                    AppLogger.error(
                      err,
                      message: 'Corrupt JSON, renaming ${item.path}',
                    );
                    unawaited(item.rename('${item.path}$_corruptFileSuffix'));
                  } else {
                    // Other errors (e.g. a temporarily unresolvable source):
                    // skip but keep the file so it can load once resolved.
                    AppLogger.warn(
                      'Error loading app ${item.path} (skipped, file kept): $err',
                    );
                  }
                }
              }
              if (app != null && !isValidAppId(app.id)) {
                AppLogger.warn(
                  'Skipping app JSON with unsafe ID: ${app.id} (${item.path})',
                );
                unawaited(item.rename('${item.path}$_corruptFileSuffix'));
                app = null;
              }
              if (app != null) {
                apps.update(
                  app.id,
                  (value) => value.copyWith(app: app!),
                  ifAbsent: () => AppInMemory(app!, null, null, null),
                );
                try {
                  // Try getting the app's source to ensure no invalid apps get loaded
                  final src = sp.getSource(
                    app.url,
                    overrideSource: app.overrideSource,
                  );
                  final sourceType = src.sourceIdentifier;
                  // If the app is installed, grab its OS data and reconcile install statuses
                  final bool wantsInstalledInfo =
                      !app.settings.getBool('trackOnly') &&
                      app.installedVersion != null;
                  final PackageInfo? installedInfo = wantsInstalledInfo
                      ? await resolveBulkOrLookup(
                          app.id,
                          installedAppsMap,
                          lookup: getInstalledInfo,
                        )
                      : installedAppsMap[app.id];
                  // Reconcile differences between the installed and recorded install info
                  final moddedApp = reconcileInstallStatus(app, installedInfo);
                  if (moddedApp != null) {
                    app = moddedApp;
                    correctedApps.add(app);
                    // Note the app ID if it was uninstalled externally
                    if (moddedApp.installedVersion == null) {
                      removedAppIds.add(moddedApp.id);
                    }
                  }
                  // Update the app in memory with install info and corrections
                  apps.update(
                    app.id,
                    (value) => value.copyWith(
                      app: app!,
                      installedInfo: installedInfo,
                      sourceType: sourceType,
                    ),
                    ifAbsent: () => AppInMemory(
                      app!,
                      null,
                      installedInfo,
                      null,
                      sourceType: sourceType,
                    ),
                  );
                } catch (e) {
                  if (e is RateLimitError || e is SocketException) {
                    AppLogger.info(
                      'Transient error loading app ${app!.id}, will retry: $e',
                    );
                  } else {
                    errors.add([app!.id, app.finalName, e.toString()]);
                  }
                }
              }
            }),
      );
      if (errors.isNotEmpty) {
        for (var error in errors) {
          AppLogger.error(
            error[2],
            message: 'Removing app ${error[0]} (${error[1]}) due to load error',
          );
        }
        unawaited(removeApps(errors.map((e) => e[0]).toList()));
        unawaited(
          NotificationsProvider().notify(
            AppsRemovedNotification(errors.map((e) => [e[1], e[2]]).toList()),
          ),
        );
      }
      // Delete externally uninstalled Apps if needed
      if (removedAppIds.isNotEmpty &&
          settingsProvider.removeOnExternalUninstall) {
        await removeApps(removedAppIds);
      }
      if (correctedApps.isNotEmpty) {
        await saveApps(
          correctedApps,
          attemptToCorrectInstallStatus: false,
          reuseInstalledInfo: true,
        );
      }
    } finally {
      loadingApps = false;
      appsLoadingCompleter?.complete();
      appsLoadingCompleter = null;
      notify();
    }
    if (!isBg && apps.isNotEmpty) {
      unawaited(
        Future(() async {
          for (final entry in apps.entries.toList()) {
            await updateAppIcon(entry.key);
            await Future<void>.delayed(Duration.zero);
          }
          notify();
        }),
      );
    }
  }

  Future<void> rememberApkLabelAndIcon(
    String appId,
    ApkLabelAndIcon apkInfo,
  ) async {
    final entry = apps[appId];
    if (entry == null || entry.installedInfo != null) return;
    if (apkInfo.packageName != appId) {
      AppLogger.warn(
        'Not keeping the APK name and icon for $appId: the APK is ${apkInfo.packageName}',
      );
      return;
    }
    await writeCachedAppIconSafely(
      File('${iconsCacheDir.path}/$appId.png'),
      apkInfo.icon,
    );
    entry.icon = apkInfo.icon;
    final label = apkInfo.label.trim();
    if (label.isNotEmpty && label != entry.app.name) {
      await saveApps(
        [entry.app.copyWith(name: label)],
        attemptToCorrectInstallStatus: false,
        reuseInstalledInfo: true,
      );
    } else {
      notify();
    }
  }

  Future<void> updateAppIcon(String? appId, {bool ignoreCache = false}) async {
    final app = apps[appId];
    final cachedIcon = File('${iconsCacheDir.path}/$appId.png');
    final cacheExists = cachedIcon.existsSync();
    final alreadyCached = isIconCacheUsable(
      ignoreCache: ignoreCache,
      cacheExists: cacheExists,
      cacheModified: cacheExists ? cachedIcon.lastModifiedSync() : null,
      packageLastUpdateTime: app?.installedInfo?.lastUpdateTime,
    );
    if (app?.icon == null || !alreadyCached) {
      Uint8List? icon;
      var needsCacheWrite = false;
      if (alreadyCached) {
        icon = await readCachedAppIconSafely(cachedIcon);
        needsCacheWrite = icon == null;
      }
      icon ??= await loadAppIconSafely(
        app?.installedInfo?.applicationInfo?.getAppIcon,
      );
      if (icon != null && (!alreadyCached || needsCacheWrite)) {
        unawaited(writeCachedAppIconSafely(cachedIcon, icon));
      }
      if (icon != null) {
        apps.update(
          apps[appId]!.app.id,
          (value) => value.copyWith(icon: icon),
          ifAbsent: () => AppInMemory(
            apps[appId]!.app,
            null,
            apps[appId]?.installedInfo,
            icon,
          ),
        );
      }
    }
  }

  /// Persists a list of [App] objects to disk as JSON files and updates in-memory state.
  ///
  /// When [reuseInstalledInfo] is true, the already-loaded [PackageInfo]/icon
  /// for each app are reused instead of re-querying the platform and
  /// re-decoding icons. This avoids expensive per-app platform-channel calls
  /// and icon decoding on the UI isolate during bulk operations like update
  /// checks, where installed info and icons don't change.
  Future<void> saveApps(
    List<App> apps, {
    bool attemptToCorrectInstallStatus = true,
    bool onlyIfExists = true,
    bool reuseInstalledInfo = false,
  }) async {
    await Future.wait(
      apps.map((a) async {
        var app = a.copyWith();
        final bool canReuse =
            reuseInstalledInfo && this.apps.containsKey(app.id);
        final PackageInfo? info = canReuse
            ? this.apps[app.id]!.installedInfo
            : await getInstalledInfo(app.id);
        final Uint8List? icon = canReuse
            ? this.apps[app.id]!.icon
            : await loadAppIconSafely(
                info?.applicationInfo?.getAppIcon,
                fallback: this.apps[app.id]?.icon,
              );
        if (!canReuse) {
          app = app.copyWith(
            name: await (info?.applicationInfo?.getAppLabel()) ?? app.name,
          );
        }
        if (attemptToCorrectInstallStatus) {
          app = reconcileInstallStatus(app, info) ?? app;
        }
        if (!onlyIfExists || this.apps.containsKey(app.id)) {
          await _writeAppJson(app);
        }
        if (this.apps.containsKey(app.id)) {
          this.apps[app.id] = this.apps[app.id]!.copyWith(
            app: app,
            installedInfo: info,
            icon: icon,
          );
        } else if (!onlyIfExists) {
          this.apps[app.id] = AppInMemory(app, null, info, icon);
        }
        if (info == null) {
          if (!settingsProvider.keepApkNameAndIcon) {
            final cachedIcon = File('${iconsCacheDir.path}/${app.id}.png');
            if (cachedIcon.existsSync()) cachedIcon.deleteSync();
          }
        } else if (!canReuse && icon != null) {
          // Persist the freshly fetched icon so future cold starts can reuse
          // it (and so a changed icon replaces the stale cached one).
          await writeCachedAppIconSafely(
            File('${iconsCacheDir.path}/${app.id}.png'),
            icon,
          );
        }
      }),
    );
    notify();
    scheduleAutoExport();
  }

  /// Deletes app JSON files, cached APKs, and icons for the given app IDs, then updates state.
  Future<void> removeApps(List<String> appIds) async {
    final apkFiles = await apkDir.list().toList();
    await Future.wait(
      appIds.map((appId) async {
        if (!isValidAppId(appId)) {
          AppLogger.warn('Refusing to delete files for unsafe app ID: $appId');
          apps.remove(appId);
          return;
        }
        final File file = File('${(await getAppsDir()).path}/$appId.json');
        if (file.existsSync()) {
          deleteFile(file);
        }
        await Future.wait(
          apkFiles
              .where(
                (element) => element.path.split('/').last.startsWith('$appId-'),
              )
              .map((element) => element.delete(recursive: true)),
        );
        final cachedIcon = File('${iconsCacheDir.path}/$appId.png');
        if (cachedIcon.existsSync()) cachedIcon.deleteSync();
        if (apps.containsKey(appId)) {
          apps.remove(appId);
        }
      }),
    );
    if (appIds.isNotEmpty) {
      notify();
      scheduleAutoExport();
    }
  }

  Future<bool> removeAppsWithModal(BuildContext context, List<App> apps) async {
    final showUninstallOption = apps
        .where(
          (a) => a.installedVersion != null && !a.settings.getBool('trackOnly'),
        )
        .isNotEmpty;
    final values = await showDialog(
      context: context,
      builder: (BuildContext ctx) {
        return GeneratedFormModal(
          primaryActionColour: Theme.of(context).colorScheme.error,
          title: plural('removeAppQuestion', apps.length),
          items: !showUninstallOption
              ? []
              : [
                  [
                    GeneratedFormSwitch(
                      'rmAppEntry',
                      label: tr('removeFromObtainium'),
                      value: settingsProvider.removeDialogRemoveEntryDefault,
                    ),
                  ],
                  [
                    GeneratedFormSwitch(
                      'uninstallApp',
                      label: tr('uninstallFromDevice'),
                      value: settingsProvider.removeDialogUninstallDefault,
                    ),
                  ],
                ],
          initValid: true,
        );
      },
    );
    if (values != null) {
      final bool uninstall =
          values['uninstallApp'] == true && showUninstallOption;
      final bool remove = values['rmAppEntry'] == true || !showUninstallOption;
      if (uninstall) {
        for (var i = 0; i < apps.length; i++) {
          if (apps[i].installedVersion != null) {
            await uninstallApp(apps[i].id);
            apps[i] = apps[i].copyWith(installedVersion: null);
          }
        }
        await saveApps(apps, attemptToCorrectInstallStatus: false);
      }
      if (remove) {
        await removeApps(apps.map((e) => e.id).toList());
      }
      return remove;
    }
    return false;
  }

  Future<void> openAppSettings(String appId) async {
    final AndroidIntent intent = AndroidIntent(
      action: 'action_application_details_settings',
      data: 'package:$appId',
    );
    await intent.launch();
  }

  void addMissingCategories(SettingsProvider settingsProvider) {
    final cats = Map<String, int>.from(settingsProvider.categories);
    apps.forEach((key, value) {
      for (var c in value.app.categories) {
        if (!cats.containsKey(c)) {
          cats[c] = generateRandomLightColor().toARGB32();
        }
      }
    });
    settingsProvider.setCategories(cats, appsProvider: this);
  }
}
