// Commands for `adb shell`, see docs/ADB.md. AdbProvider.kt carries them here
// from the shell and the answers back.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:permission_handler/permission_handler.dart';

typedef AdbProgress = void Function(Map<String, dynamic> progress);

/// What a command was given: its query parameters, and the text written to
/// `input/<name>` if it has an `input` parameter.
class AdbRequest {
  final Map<String, String> params;
  final String? input;
  final AdbProgress onProgress;

  bool _cancelled = false;
  void Function()? _onCancel;

  bool get isCancelled => _cancelled;

  /// Stops the work when the shell stops reading. Set while there is any.
  set onCancel(void Function()? stop) {
    _onCancel = stop;
    if (_cancelled) stop?.call();
  }

  void cancel() {
    _cancelled = true;
    _onCancel?.call();
  }

  AdbRequest(this.params, {this.input, required this.onProgress});

  String require(String name) {
    final value = params[name];
    if (value == null || value.isEmpty) {
      throw AdbError('BAD_REQUEST', 'Missing parameter: $name');
    }
    return value;
  }

  bool flag(String name) => switch (params[name]) {
    null || 'false' => false,
    'true' => true,
    _ => throw AdbError('BAD_REQUEST', '$name must be true or false'),
  };

  /// App IDs from `id=a,b`, or null when the command is for all apps.
  List<String>? get ids => params['id']
      ?.split(',')
      .map((id) => id.trim())
      .where((id) => id.isNotEmpty)
      .toList();
}

/// An error the shell gets as `{"code": ..., "message": ...}`.
class AdbError implements Exception {
  final String code;
  final String message;

  const AdbError(this.code, this.message);

  factory AdbError.from(Object error) => switch (error) {
    AdbError() => error,
    CancellationException() => const AdbError('CANCELLED', 'Cancelled'),
    ObtainiumError() => AdbError(error.code, _withoutTokens('$error')),
    _ => AdbError('UNEXPECTED', _withoutTokens('$error')),
  };

  /// Errors name the URL that failed, which has the token for some sources.
  static String _withoutTokens(String message) => message.replaceAllMapped(
    RegExp(r'([?&][^=&\s]*token=)[^&\s)]+', caseSensitive: false),
    (match) => '${match[1]}***',
  );

  Map<String, dynamic> toJson() => {'code': code, 'message': message};
}

class AdbCommand {
  final String help;
  final Map<String, String> params;
  final Future<Object?> Function(AppsProvider apps, AdbRequest request) run;

  const AdbCommand(this.help, this.run, {this.params = const {}});
}

const _idParam = 'App ID, or several separated by commas. Default: all apps.';

final Map<String, AdbCommand> adbCommands = {
  'help': AdbCommand('Lists the commands.', (_, _) async => _help()),
  'status': AdbCommand(
    'Number of apps, IDs of apps with an update, and what is going on.',
    (apps, _) async => {
      'apps': apps.apps.length,
      'updates': apps.findAppIdsWithPendingUpdates(installedOnly: true),
      'checking': apps.updateCheckCompleter != null,
      'installing': [
        for (final a in apps.apps.values)
          if (a.downloadProgress != null) a.app.id,
      ],
    },
  ),
  'list': AdbCommand('Lists apps with their installed and latest versions.', (
    apps,
    request,
  ) async {
    final updatesOnly = request.flag('updates');
    final updates = apps
        .findAppIdsWithPendingUpdates(installedOnly: true)
        .toSet();
    return [
      for (final app in _select(apps, request.ids))
        if (!updatesOnly || updates.contains(app.id))
          describeApp(app, hasUpdate: updates.contains(app.id)),
    ];
  }, params: {'id': _idParam, 'updates': 'true: only apps with an update.'}),
  'check': const AdbCommand(
    'Checks for updates.',
    _check,
    params: {'id': _idParam},
  ),
  'update': const AdbCommand(
    'Downloads and installs updates the way background updates do, so only '
    'where Android lets Obtainium install without asking. Use download for '
    'the rest.',
    _update,
    params: {'id': '$_idParam An app that is not installed must be named.'},
  ),
  'download': const AdbCommand(
    'Downloads the latest release of an app and checks its signature. The '
    'shell can then install it without a prompt: read each of the returned '
    'files with file?path=... into pm install, then call installed. Files '
    'in obb belong into /sdcard/Android/obb/<id>/.',
    _download,
    params: {'id': 'App ID.'},
  ),
  'installed': const AdbCommand(
    'Records that the shell has installed a version, and deletes the download.',
    _installed,
    params: {
      'id': 'App ID.',
      'version': 'The version from download. Default: the latest.',
      'versionCode':
          'From download, to make sure that it is what is installed.',
    },
  ),
  'add': const AdbCommand(
    'Adds an app by the URL of its source.',
    _add,
    params: {
      'url': 'Source URL.',
      'source': 'Source to use instead of the one the URL suggests.',
      'input': 'Name of an input with additionalSettings, as in an export.',
    },
  ),
  'remove': AdbCommand('Removes apps from Obtainium. They stay installed.', (
    apps,
    request,
  ) async {
    request.require('id');
    final ids = _select(apps, request.ids).map((app) => app.id).toList();
    await apps.removeApps(ids);
    return {'removed': ids};
  }, params: {'id': 'App ID, or several separated by commas.'}),
  'export': AdbCommand(
    'Exports apps in the format of the Import/Export page, without tokens.',
    (apps, request) async {
      final ids = request.ids;
      if (ids != null) _select(apps, ids);
      return apps.generateExportJSON(
        appIds: ids,
        overrideExportSettings: request.flag('settings') ? 1 : 0,
        installedOnly: false,
      );
    },
    params: {'id': _idParam, 'settings': 'true: include the settings.'},
  ),
  'import': AdbCommand(
    'Imports an export, or a changed part of one. Existing apps are replaced.',
    (apps, request) async {
      final input = request.input;
      if (input == null) {
        throw const AdbError('BAD_REQUEST', 'Missing parameter: input');
      }
      try {
        jsonDecode(input);
      } on FormatException catch (e) {
        throw AdbError('BAD_REQUEST', 'The input is not JSON: ${e.message}');
      }
      // Exports leave tokens out, so an app that comes back without its token
      // was edited, not meant to lose it.
      final tokens = {
        for (final a in apps.apps.values)
          a.app.id: {
            for (final e in a.app.additionalSettings.entries)
              if (e.key.endsWith('-creds')) e.key: e.value,
          },
      };
      final imported = await apps.import(input);
      await apps.saveApps([
        for (final app in imported.key)
          if (tokens[app.id]?.isNotEmpty ?? false)
            apps.apps[app.id]!.app.copyWith(
              additionalSettings: {
                ...tokens[app.id]!,
                ...apps.apps[app.id]!.app.additionalSettings,
              },
            ),
      ]);
      return {
        'imported': [for (final app in imported.key) app.id],
        'settings': imported.value,
      };
    },
    params: {'input': 'Name of the input the JSON was written to.'},
  ),
};

Map<String, dynamic> _help() => {
  'usage':
      "content read --uri 'content://<package>.adb/<command>?<parameter>=<value>'",
  'input': "content write --uri 'content://<package>.adb/input/<name>' < file",
  'answer':
      'JSON Lines: {"progress": ...} while working, then {"ok": true, '
      '"result": ...} or {"ok": false, "error": {"code": ..., "message": ...}}',
  'commands': {
    for (final MapEntry(:key, :value) in adbCommands.entries)
      key: {'help': value.help, 'params': value.params},
  },
};

/// The app as `list` shows it.
Map<String, dynamic> describeApp(App app, {required bool hasUpdate}) => {
  'id': app.id,
  'name': app.finalName,
  'author': app.finalAuthor,
  'url': app.url,
  'installed': app.installedVersion,
  'latest': app.latestVersion,
  'update': hasUpdate,
  if (app.disabled) 'disabled': true,
  if (app.settings.getBool('trackOnly')) 'trackOnly': true,
  'released': app.releaseDate?.toUtc().toIso8601String(),
  'checked': app.lastUpdateCheck?.toUtc().toIso8601String(),
};

Map<String, dynamic> _describe(AppsProvider apps, String id) => describeApp(
  apps.apps[id]!.app,
  hasUpdate: apps
      .findAppIdsWithPendingUpdates(installedOnly: true)
      .contains(id),
);

List<App> _select(AppsProvider apps, List<String>? ids) {
  if (ids == null) {
    return [for (final a in apps.apps.values) a.app]..sort(
      (a, b) => a.finalName.toLowerCase().compareTo(b.finalName.toLowerCase()),
    );
  }
  return [
    for (final id in ids)
      apps.apps[id]?.app ??
          (throw AdbError('NOT_FOUND', 'No such app in Obtainium: $id')),
  ];
}

/// The app a command that downloads or deletes files is for. One at a time:
/// downloads of the same app would use the same files.
App _selectOne(AppsProvider apps, AdbRequest request) {
  final app = _select(apps, [request.require('id')]).single;
  if (apps.apps[app.id]!.downloadProgress != null) {
    throw AdbError('BUSY', '${app.id} is being downloaded or installed');
  }
  return app;
}

Map<String, dynamic> _errorsToJson(MultiAppMultiError errors) => {
  for (final MapEntry(:key, :value) in errors.rawErrors.entries)
    key: AdbError.from(value as Object).toJson(),
};

Future<Object?> _check(AppsProvider apps, AdbRequest request) async {
  final ids = request.ids;
  if (ids != null) _select(apps, ids);
  // Wait for a check that is not ours, so that it isn't ours to cancel either.
  while (apps.updateCheckCompleter != null) {
    await apps.updateCheckCompleter!.future.catchError((_) => <App>[]);
  }
  if (request.isCancelled) throw CancellationException();
  request.onCancel = apps.cancelUpdateCheck;
  void report() {
    final done = apps.refreshProgress.value;
    if (done != null) request.onProgress({'percent': (done * 100).floor()});
  }

  apps.refreshProgress.addListener(report);
  MultiAppMultiError? errors;
  try {
    await apps.checkUpdates(specificIds: ids, forceAll: true);
  } on CheckUpdatesException catch (e) {
    errors = e.errors;
  } finally {
    apps.refreshProgress.removeListener(report);
    request.onCancel = null;
  }
  final updates = apps.findAppIdsWithPendingUpdates(installedOnly: true);
  return {
    'updates': [
      for (final app in _select(apps, ids))
        if (updates.contains(app.id)) describeApp(app, hasUpdate: true),
    ],
    'errors': errors == null ? {} : _errorsToJson(errors),
  };
}

Future<Object?> _update(AppsProvider apps, AdbRequest request) async {
  final selected = _select(
    apps,
    request.ids ?? apps.findAppIdsWithPendingUpdates(installedOnly: true),
  );
  final ids = <String>[];
  final skipped = <String, String>{};
  for (final app in selected) {
    if (app.settings.getBool('trackOnly')) {
      skipped[app.id] = 'TRACK_ONLY';
    } else if (apps.apps[app.id]!.downloadProgress != null) {
      skipped[app.id] = 'BUSY';
    } else if (!await apps.canInstallSilentlyInBackground(app)) {
      skipped[app.id] = 'NEEDS_PROMPT';
    } else if (apps.getInstaller(app).modeKey == 'stock' &&
        !await Permission.requestInstallPackages.isGranted) {
      // Asking for it would open a settings page.
      skipped[app.id] = 'NO_PERMISSION';
    } else {
      ids.add(app.id);
    }
  }
  Future<List<int?>> updateTimes() => Future.wait(
    ids.map((id) async => (await getInstalledInfo(id))?.lastUpdateTime),
  );
  final before = await updateTimes();
  final stop = _followDownloads(apps, ids, request);
  final errors = <String, dynamic>{};
  try {
    await apps.downloadAndInstallLatestApps(ids, null);
  } on MultiAppMultiError catch (e) {
    errors.addAll(_errorsToJson(e));
  } finally {
    stop();
  }
  // Ask the device: a background install may fail without an error.
  final after = await updateTimes();
  final installed = [
    for (var i = 0; i < ids.length; i++)
      if (after[i] != null && after[i] != before[i]) ids[i],
  ];
  for (final id in ids) {
    if (!installed.contains(id)) {
      errors[id] ??= const AdbError(
        'NOT_INSTALLED',
        'Android has not confirmed the installation',
      ).toJson();
    }
  }
  return {'installed': installed, 'skipped': skipped, 'errors': errors};
}

Future<Object?> _download(AppsProvider apps, AdbRequest request) async {
  final id = _selectOne(apps, request).id;
  final stop = _followDownloads(apps, [id], request);
  try {
    final download = await apps.downloadForShell(id);
    int? versionCode;
    for (final apk in download.apks) {
      // Android doesn't read this from a split.
      versionCode ??= (await packageManager.getPackageArchiveInfo(
        archiveFilePath: apk.path,
      ))?.versionCode;
    }
    Future<List<Object>> describe(List<File> files) => Future.wait(
      files.map((f) async => {'path': f.path, 'size': await f.length()}),
    );
    return {
      'id': download.app.id,
      'version': download.app.latestVersion,
      'versionCode': versionCode,
      'files': await describe(download.apks),
      if (download.obbs.isNotEmpty) 'obb': await describe(download.obbs),
    };
  } finally {
    stop();
  }
}

Future<Object?> _installed(AppsProvider apps, AdbRequest request) async {
  final app = _selectOne(apps, request);
  final info = await getInstalledInfo(app.id);
  final versionCode = request.params['versionCode'];
  if (info == null ||
      (versionCode != null && '${info.versionCode}' != versionCode)) {
    throw AdbError(
      'NOT_INSTALLED',
      '${app.id} is ${info == null ? 'not installed' : 'installed as ${info.versionCode}'}',
    );
  }
  await apps.recordShellInstall(
    app.id,
    request.params['version'] ?? app.latestVersion,
  );
  return _describe(apps, app.id);
}

Future<Object?> _add(AppsProvider apps, AdbRequest request) async {
  final url = request.require('url');
  final overrideSource = request.params['source'];
  final sources = SourceProvider();
  final source = sources.getSource(url, overrideSource: overrideSource);
  final Map<String, dynamic> settings;
  try {
    settings = {
      ...getDefaultValuesFromFormItems(
        source.combinedAppSpecificSettingFormItems,
      ),
      if (request.input != null)
        ...jsonDecode(request.input!) as Map<String, dynamic>,
    };
  } on Object {
    throw const AdbError('BAD_REQUEST', 'The input is not a JSON object');
  }
  var app = await sources.getApp(
    source,
    url,
    settings,
    sourceIsOverriden: overrideSource != null,
    inferAppIdIfOptional: true,
  );
  final trackOnly = app.settings.getBool('trackOnly');
  if (isTempId(app) && !trackOnly) {
    // Only the APK itself tells which app this is.
    request.onCancel = () => apps.cancelDownload(app.id);
    final download = await apps.downloadApp(app, null);
    app = app.copyWith(
      id: switch (download) {
        DownloadedApk(:final appId) || DownloadedDir(:final appId) => appId,
        _ => throw ObtainiumError(tr('downloadFailed')),
      },
    );
  }
  if (apps.apps.containsKey(app.id)) {
    throw AdbError('ALREADY_ADDED', 'Already in Obtainium: ${app.id}');
  }
  if (trackOnly ||
      !resolveVersionPlan(
        source.versionCapabilities,
        app.additionalSettings,
      ).matchingEnabled) {
    app = app.copyWith(installedVersion: app.latestVersion);
  }
  await apps.saveApps([app], onlyIfExists: false);
  return _describe(apps, app.id);
}

/// Reports the download progress of [ids], and lets the shell cancel them,
/// until the returned function is called.
void Function() _followDownloads(
  AppsProvider apps,
  List<String> ids,
  AdbRequest request,
) {
  final last = <String, int>{};
  void report() {
    for (final id in ids) {
      // The next one of several may have only started after the others stopped.
      if (request.isCancelled && (apps.apps[id]?.downloadProgress ?? -1) == 0) {
        scheduleMicrotask(() => apps.cancelDownload(id));
      }
      final percent = apps.apps[id]?.downloadProgress?.floor();
      if (percent == null || percent == last[id]) continue;
      last[id] = percent;
      request.onProgress(
        percent < 0
            ? {'id': id, 'installing': true}
            : {'id': id, 'percent': percent},
      );
    }
  }

  apps.addListener(report);
  request.onCancel = () => ids.forEach(apps.cancelDownload);
  return () {
    apps.removeListener(report);
    request.onCancel = null;
  };
}

/// Runs [command] and returns the last line of its answer.
Future<Map<String, dynamic>> runAdbCommand(
  String command,
  AppsProvider apps,
  AdbRequest request,
) async {
  try {
    final adbCommand = adbCommands[command];
    if (adbCommand == null) {
      throw AdbError('UNKNOWN_COMMAND', 'No such command: $command. Try help.');
    }
    for (final name in request.params.keys) {
      if (!adbCommand.params.containsKey(name)) {
        throw AdbError('BAD_REQUEST', 'Unknown parameter: $name. Try help.');
      }
    }
    return {'ok': true, 'result': await adbCommand.run(apps, request)};
  } catch (e, stack) {
    final error = AdbError.from(e);
    if (error.code == 'UNEXPECTED') {
      AppLogger.error(e, stackTrace: stack, message: 'adb command $command');
    }
    return {'ok': false, 'error': error.toJson()};
  }
}

/// Takes commands from AdbProvider.kt until the isolate ends.
class AdbControl {
  static const _channel = MethodChannel('dev.imranr.obtainium/adb');

  /// Completes with the provider to run commands on once it is ready.
  final Future<AppsProvider> _apps;

  final _requests = <Object?, AdbRequest>{};

  AdbControl(this._apps);

  Future<void> listen() async {
    // A failure to load is reported to the command that needs the apps.
    _apps.ignore();
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'run':
          unawaited(_run(call.arguments as Map));
        case 'cancel':
          _requests[call.arguments]?.cancel();
        // The engine without UI has saved apps while this one was open.
        case 'reload':
          await (await _apps).loadApps();
      }
    });
    await _channel.invokeMethod<void>('ready');
  }

  Future<void> _run(Map<Object?, Object?> call) async {
    final id = call['id'];
    Future<void> send(String method, String line) =>
        _channel.invokeMethod<void>(method, {'id': id, 'line': line});

    final request = AdbRequest(
      (call['params'] as Map).cast<String, String>(),
      input: call['input'] as String?,
      onProgress: (progress) =>
          unawaited(send('progress', jsonEncode({'progress': progress}))),
    );
    _requests[id] = request;
    String answer;
    try {
      final apps = await _apps;
      // The shell may have (un)installed apps since the last command, and the
      // background check may have changed the files.
      if (!apps.areDownloadsRunning() && apps.updateCheckCompleter == null) {
        await apps.loadApps();
      }
      answer = jsonEncode(
        await runAdbCommand(call['command'] as String, apps, request),
      );
    } catch (e, stack) {
      AppLogger.error(e, stackTrace: stack, message: 'adb control failed');
      answer = jsonEncode({'ok': false, 'error': AdbError.from(e).toJson()});
    }
    _requests.remove(id);
    await send('done', answer);
  }
}
