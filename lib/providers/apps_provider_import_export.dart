import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';

import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/core/logging/app_logger.dart';

import 'package:obtainium/providers/app_json_migration.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/document_tree_bridge.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/app_id_utils.dart';
import 'package:shared_storage/shared_storage.dart' as saf;

String? resolveImportedInstalledVersion(
  App app,
  String? deviceInstalledVersion,
) {
  if (deviceInstalledVersion != null) return deviceInstalledVersion;
  if (app.settings.getBool('trackOnly') ||
      versionSourceIsReleaseDate(app.additionalSettings) ||
      versionSourceIsPseudoOnly(app.additionalSettings) ||
      !installedVersionMatchingEnabled(app.settings)) {
    return app.installedVersion;
  }
  return null;
}

App prepareImportedApp(App app, String? deviceInstalledVersion) {
  return app.copyWith(
    installedVersion: resolveImportedInstalledVersion(
      app,
      deviceInstalledVersion,
    ),
    allowIdChange: false,
  );
}

/// Import/export of app configurations for [AppsProvider].
extension AppsProviderImportExport on AppsProvider {
  /// Builds an exportable JSON map containing app data and optionally settings.
  Map<String, dynamic> generateExportJSON({
    List<String>? appIds,
    int? overrideExportSettings,
  }) {
    int shouldExportSettings = settingsProvider.exportSettings;
    if (overrideExportSettings != null) {
      shouldExportSettings = overrideExportSettings;
    }
    final appList = apps.values
        .where((e) => appIds == null || appIds.contains(e.app.id))
        .where(
          (e) =>
              !settingsProvider.exportInstalledOnly ||
              e.app.installedVersion != null,
        )
        .map((e) {
          final json = e.app.toJson();
          if (shouldExportSettings < 2) {
            // Per-app credentials (e.g. github-creds) live inside
            // additionalSettings, not prefs, so they must be stripped here
            // too when the export is not meant to include secrets.
            final additionalSettings =
                jsonDecode(json['additionalSettings'] as String)
                    as Map<String, dynamic>;
            additionalSettings.removeWhere((key, _) => key.endsWith('-creds'));
            json['additionalSettings'] = jsonEncode(additionalSettings);
          }
          return json;
        })
        .toList();
    Map<String, dynamic>? settingsMap;
    if (shouldExportSettings > 0) {
      final settingsValueKeys = settingsProvider.prefs?.getKeys().toSet();
      if (shouldExportSettings < 2) {
        settingsValueKeys?.removeWhere((k) => k.endsWith('-creds'));
      }
      settingsMap = Map<String, Object?>.fromEntries(
        (settingsValueKeys
                ?.map((key) => MapEntry(key, settingsProvider.prefs?.get(key)))
                .toList()) ??
            [],
      );
    }
    final schema = ExportSchema(
      schemaVersion: currentExportSchemaVersion,
      exportedAt: DateTime.now().toIso8601String(),
      appVersion: kPackageVersion,
      apps: appList,
      settings: settingsMap,
    );
    return schema.toJson();
  }

  /// Returns the app IDs contained in an import payload without applying it.
  ///
  /// Supports the current schema (`{schemaVersion, apps: [...]}`), the legacy
  /// `{apps: [...]}` wrapper and the older bare list format. Throws if the
  /// payload isn't decodable JSON, mirroring [import].
  List<String> appIdsInImportJSON(String appsJSON) {
    final decoded = jsonDecode(appsJSON);
    final List<dynamic> appMaps;
    if (decoded is Map) {
      appMaps = (decoded['apps'] as List<dynamic>?) ?? const [];
    } else if (decoded is List) {
      appMaps = decoded;
    } else {
      return const [];
    }
    return appMaps
        .whereType<Map>()
        .map((e) => e['id'])
        .whereType<String>()
        .toList();
  }

  /// Exports all app data (and optionally settings) as a JSON file to the configured export directory.
  Future<String?> export({
    bool pickOnly = false,
    isAuto = false,
    SettingsProvider? sp,
  }) async {
    final SettingsProvider settingsProvider = sp ?? this.settingsProvider;
    final customName = settingsProvider.autoExportFileName;
    final hasCustomName = customName != null && customName.isNotEmpty;
    var exportDir = await settingsProvider.getExportDir();
    // The fixed name plus the "name (1).json" copies storage makes while the
    // old file still holds the name, so leftover copies get cleaned up too.
    final fixedName = RegExp(
      '^${RegExp.escape(customName ?? '')}( \\(\\d+\\))?\\.json\$',
    );
    bool matchesAutoExportName(String name) =>
        name.endsWith('-auto.json') ||
        (hasCustomName && fixedName.hasMatch(name));
    // A failed delete only leaves an extra old file behind, so it is logged
    // instead of failing an export that was already written.
    Future<void> deleteOldExport(
      String name,
      Future<bool?> Function() delete,
    ) async {
      try {
        if (await delete() == false) throw StateError('not deleted');
      } catch (e) {
        AppLogger.warn('Could not delete old export $name: $e');
      }
    }

    if (isAuto) {
      if (!settingsProvider.autoExportOnChanges) {
        return null;
      }
      if (exportDir == null) {
        if (settingsProvider.prefs?.getString('exportDir') != null) {
          AppLogger.info(
            'Auto-export skipped: export directory permission unavailable',
          );
        }
        return null;
      }
    }
    if (exportDir == null || pickOnly) {
      await settingsProvider.pickExportDir();
      exportDir = await settingsProvider.getExportDir();
    }
    if (exportDir == null) {
      return null;
    }
    String? returnPath;
    if (!pickOnly) {
      const encoder = JsonEncoder.withIndent('    ');
      final Map<String, dynamic> finalExport = generateExportJSON();
      final bytes = Uint8List.fromList(
        utf8.encode(encoder.convert(finalExport)),
      );
      // In auto mode a custom name gives a fixed file that's overwritten each
      // time, instead of a new timestamped file per change.
      final displayName = (isAuto && hasCustomName)
          ? '$customName.json'
          : '${tr('obtainiumExportHyphenatedLowercase')}-${DateTime.now().toIso8601String().replaceAll(':', '-')}${isAuto ? '-auto' : ''}.json';
      // The previous auto-exports are listed first but only deleted once the
      // new export is written, so a failed or interrupted export keeps the
      // last good one (#3602).
      if (exportDir.toString() == kDownloadsExportDir) {
        final bridge = DocumentTreeBridge.instance;
        Future<String> write() async {
          final path = await bridge.exportToDownloads(
            name: displayName,
            mimeType: 'application/json',
            bytes: bytes,
          );
          if (path == null) {
            throw ObtainiumError(tr('unexpectedError'));
          }
          return path;
        }

        final before = isAuto
            ? await bridge.downloadsExports()
            : const <DownloadsExport>[];
        returnPath = await write();
        final old = before.where((f) => matchesAutoExportName(f.name)).toList();
        for (final f in old) {
          await deleteOldExport(f.name, () async {
            await bridge.deleteDownloadsExport(f.uri);
            return true;
          });
        }
        if (isAuto && hasCustomName && old.isNotEmpty) {
          // MediaStore never overwrites, so while the old file still had the
          // fixed name the new one was saved as e.g. "name (1).json". There's
          // no rename call, so write it again now that the name is free and
          // delete that copy.
          final known = before.map((f) => f.uri).toSet();
          final copies = (await bridge.downloadsExports())
              .where(
                (f) =>
                    !known.contains(f.uri) &&
                    f.name != displayName &&
                    fixedName.hasMatch(f.name),
              )
              .toList();
          if (copies.isNotEmpty) {
            returnPath = await write();
            for (final f in copies) {
              await deleteOldExport(f.name, () async {
                await bridge.deleteDownloadsExport(f.uri);
                return true;
              });
            }
          }
        }
      } else {
        // Match on the display name: a listed file's URI ends in the
        // provider's document ID (e.g. "primary:Backups/name.json"), which
        // never equals a fixed file name.
        final before = isAuto
            ? await saf
                  .listFiles(
                    exportDir,
                    columns: [
                      saf.DocumentFileColumn.id,
                      saf.DocumentFileColumn.displayName,
                    ],
                  )
                  .toList()
            : const <saf.DocumentFile>[];
        final result = await saf.createFile(
          exportDir,
          displayName: displayName,
          mimeType: 'application/json',
          bytes: bytes,
        );
        // shared_storage never answers when the document can't be created or
        // written, so a failed write can also hang here; either way nothing
        // has been deleted yet.
        if (result == null) {
          throw ObtainiumError(tr('unexpectedError'));
        }
        for (final f in before.where(
          (f) =>
              f.uri != result.uri &&
              matchesAutoExportName(f.name ?? f.uri.pathSegments.last),
        )) {
          await deleteOldExport(f.name ?? '${f.uri}', () => saf.delete(f.uri));
        }
        if (isAuto &&
            hasCustomName &&
            result.name != null &&
            result.name != displayName) {
          // The old file still had the fixed name, so the provider saved the
          // new one as e.g. "name (1).json". Take the fixed name now.
          if (await saf.renameTo(result.uri, displayName) == null) {
            AppLogger.warn(
              'Auto-export saved as ${result.name}: renaming to $displayName failed',
            );
          }
        }
        returnPath = exportDir.pathSegments
            .join('/')
            .replaceFirst(RegExp(r'^tree/[^:]+:'), '/');
      }
    }
    return returnPath;
  }

  /// Imports apps (and optionally settings) from a JSON string, returning the parsed apps and a settings-present flag.
  Future<MapEntry<List<App>, bool>> import(String appsJSON) async {
    dynamic decodedJSON;
    try {
      decodedJSON = jsonDecode(appsJSON);
    } catch (e) {
      throw ObtainiumError('${tr('failedToImport')}: ${e.toString()}');
    }
    final hasSchemaVersion =
        decodedJSON is Map && decodedJSON.containsKey('schemaVersion');
    List<App> importedApps;
    ExportSchema? schema;
    try {
      if (hasSchemaVersion) {
        schema = ExportSchema.fromJson(decodedJSON as Map<String, dynamic>);
        importedApps = schema.apps.map(appFromStoredJson).toList();
      } else {
        final newFormat = decodedJSON is! List;
        importedApps =
            ((newFormat ? decodedJSON['apps'] : decodedJSON) as List<dynamic>)
                .map((e) => appFromStoredJson(e))
                .toList();
      }
    } catch (e) {
      throw ObtainiumError('${tr('failedToImport')}: ${e.toString()}');
    }
    for (final app in importedApps) {
      if (!isValidAppId(app.id)) {
        AppLogger.warn('Rejected import with unsafe app ID: ${app.id}');
        throw ObtainiumError(tr('invalidInput'));
      }
    }
    await waitForAppsToLoad();
    for (var i = 0; i < importedApps.length; i++) {
      final a = importedApps[i];
      final installedInfo = await getInstalledInfo(a.id);
      importedApps[i] = prepareImportedApp(
        a,
        realInstalledVersionOf(a, installedInfo),
      );
    }
    await saveApps(importedApps, onlyIfExists: false);
    bool hasSettings = false;
    if (hasSchemaVersion && schema != null) {
      if (schema.settings != null) {
        hasSettings = true;
        _applyImportedSettings(schema.settings!);
      }
    } else if (decodedJSON is! List && decodedJSON['settings'] != null) {
      hasSettings = true;
      _applyImportedSettings(decodedJSON['settings'] as Map<String, Object?>);
    }
    return MapEntry<List<App>, bool>(importedApps, hasSettings);
  }

  void _applyImportedSettings(Map<String, dynamic> settingsMap) {
    settingsMap.forEach((key, value) {
      if (value is int) {
        settingsProvider.prefs?.setInt(key, value);
      } else if (value is double) {
        settingsProvider.prefs?.setDouble(key, value);
      } else if (value is bool) {
        settingsProvider.prefs?.setBool(key, value);
      } else if (value is List) {
        settingsProvider.prefs?.setStringList(
          key,
          value.whereType<String>().toList(),
        );
      } else if (value is String) {
        settingsProvider.setSettingString(key, value);
      }
    });
  }
}

const int currentExportSchemaVersion = 2;
const String kPackageVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.0.0',
);

class ExportSchema {
  final int schemaVersion;
  final String exportedAt;
  final String appVersion;
  final List<Map<String, dynamic>> apps;
  final Map<String, dynamic>? settings;

  ExportSchema({
    required this.schemaVersion,
    required this.exportedAt,
    required this.appVersion,
    required this.apps,
    this.settings,
  });

  factory ExportSchema.fromJson(Map<String, dynamic> json) {
    final schemaVersion = json['schemaVersion'] as int? ?? 1;
    if (schemaVersion > currentExportSchemaVersion) {
      throw FormatException(
        'Export was created by a newer version of Obtainium '
        '(schema v$schemaVersion, current is v$currentExportSchemaVersion). '
        'Please update Obtainium to import this file.',
      );
    }
    return ExportSchema(
      schemaVersion: schemaVersion,
      exportedAt: json['exportedAt'] as String? ?? '',
      appVersion: json['appVersion'] as String? ?? '',
      apps:
          (json['apps'] as List<dynamic>?)
              ?.map((e) => e as Map<String, dynamic>)
              .toList() ??
          [],
      settings: json['settings'] as Map<String, dynamic>?,
    );
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': currentExportSchemaVersion,
    'exportedAt': exportedAt,
    'appVersion': appVersion,
    'apps': apps,
    'settings': settings,
  };
}
