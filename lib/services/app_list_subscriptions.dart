// App list subscriptions: the stored state, fetching a published list, and
// deciding which of its entries have to be applied.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/foundation.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/app_json_migration.dart';
import 'package:obtainium/providers/apps_provider_import_export.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/app_id_utils.dart';
import 'package:path_provider/path_provider.dart';

/// A subscribed app list and what was last applied from it.
class AppListSubscription {
  final String url;

  /// Hash of the last seen definition of each app, by app ID. Entries the
  /// publisher drops are kept, so a list that is briefly incomplete does not
  /// overwrite local edits (or bring back removed apps) once it is restored.
  final Map<String, String> applied;
  final DateTime? lastSync;
  final String? lastError;

  const AppListSubscription({
    required this.url,
    this.applied = const {},
    this.lastSync,
    this.lastError,
  });

  AppListSubscription withError(String error) => AppListSubscription(
    url: url,
    applied: applied,
    lastSync: lastSync,
    lastError: error,
  );

  factory AppListSubscription.fromJson(String url, Map<String, dynamic> json) =>
      AppListSubscription(
        url: url,
        applied: Map<String, String>.from(json['applied'] as Map? ?? const {}),
        lastSync: json['lastSync'] == null
            ? null
            : DateTime.fromMicrosecondsSinceEpoch(json['lastSync'] as int),
        lastError: json['lastError'] as String?,
      );

  Map<String, dynamic> toJson() => {
    'applied': applied,
    'lastSync': lastSync?.microsecondsSinceEpoch,
    'lastError': lastError,
  };
}

/// Persists the sync state of the subscribed lists, whose URLs are in
/// [SettingsProvider.appListSubscriptions]. The state is kept in a file because
/// the background isolate also writes it, and preferences are cached per
/// isolate. Listeners are notified of the changes made in this isolate.
class AppListSubscriptionStore extends ChangeNotifier {
  AppListSubscriptionStore._()
    : _directoryProvider = getApplicationSupportDirectory;

  @visibleForTesting
  AppListSubscriptionStore.forTesting(this._directoryProvider);

  static final AppListSubscriptionStore instance = AppListSubscriptionStore._();

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async =>
      File('${(await _directoryProvider()).path}/app_list_subscriptions.json');

  Future<List<AppListSubscription>> load(List<String> urls) async {
    final states = _read(await _file());
    return [
      for (final url in urls)
        AppListSubscription.fromJson(
          url,
          states[url] as Map<String, dynamic>? ?? const {},
        ),
    ];
  }

  Future<void> save(List<AppListSubscription> subscriptions) => _update(
    (states) => states.addAll({for (final s in subscriptions) s.url: s}),
  );

  Future<void> remove(String url) => _update((states) => states.remove(url));

  Future<void> _update(void Function(Map<String, dynamic>) change) async {
    final file = await _file();
    final states = _read(file);
    change(states);
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(states), flush: true);
    tmp.renameSync(file.path);
    notifyListeners();
  }

  Map<String, dynamic> _read(File file) {
    if (!file.existsSync()) return {};
    final contents = file.readAsStringSync();
    try {
      return jsonDecode(contents) as Map<String, dynamic>;
    } catch (e) {
      AppLogger.error(e, message: 'Corrupt app list state, resetting');
      file.renameSync('${file.path}.corrupt');
      return {};
    }
  }
}

/// Resolves a subscription [url] to the address its JSON is served from.
/// GitHub file pages are mapped to their raw contents.
Uri resolveAppListUrl(String url) {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
    throw ObtainiumError(tr('subscriptionHttpsOnly'));
  }
  final filePage = RegExp(
    r'^/([^/]+/[^/]+)/(?:blob|raw)/(.+)$',
  ).firstMatch(uri.path);
  if (uri.host == 'github.com' && filePage != null) {
    return Uri.parse(
      'https://raw.githubusercontent.com/${filePage[1]}/${filePage[2]}',
    );
  }
  return uri;
}

const _gitHubHosts = {
  'github.com',
  'raw.githubusercontent.com',
  'api.github.com',
};

/// Downloads the app list at [url]. The configured GitHub token is only sent to
/// GitHub itself; [HttpService] drops it when redirected to another origin.
Future<String> fetchAppList(String url, {HttpService? httpService}) async {
  final uri = resolveAppListUrl(url);
  final service = httpService ?? HttpService();
  final token = _gitHubHosts.contains(uri.host)
      ? await GitHub().getTokenIfAny({})
      : null;
  final headers = {
    if (uri.host == 'api.github.com')
      HttpHeaders.acceptHeader: 'application/vnd.github.raw+json',
    if (token != null) HttpHeaders.authorizationHeader: 'Token $token',
  };
  final settings = {'url': uri.toString()};
  var res = await service.request('GET', headers, settings);
  if (res.statusCode != 200 && token != null) {
    // A token that is not valid for this repository must not block public ones.
    headers.remove(HttpHeaders.authorizationHeader);
    res = await service.request('GET', headers, settings);
  }
  if (res.statusCode != 200) {
    throw HTTPStatusError(
      res.statusCode,
      tr('errorWithHttpStatusCode', args: [res.statusCode.toString()]),
    );
  }
  return utf8.decode(res.bodyBytes);
}

/// The part of an app's [settings] a list may define: no credentials and no
/// state recorded by update checks (underscore keys). Sorted, so that the
/// encoded form can be compared.
Map<String, dynamic> _publishedSettings(Map<String, dynamic> settings) =>
    SplayTreeMap<String, dynamic>.of(settings)
      ..removeWhere((key, _) => key.startsWith('_') || key.endsWith('-creds'));

/// The publisher-controlled part of an app's stored [json], comparable.
String _definitionOf(Map<String, dynamic> json) => jsonEncode([
  json['url'],
  json['overrideSource'],
  _publishedSettings(jsonDecode(json['additionalSettings'] ?? '{}')),
  json['author'],
  json['name'],
  json['preferredApkIndex'],
]);

/// An app in a subscribed list. [hash] identifies the definition as published,
/// before migrations, so an Obtainium update alone never changes it.
typedef AppListEntry = ({App app, String hash});

/// Parses an app list in any of the export formats (see
/// [AppsProviderImportExport.import]). Invalid entries are skipped; settings
/// are ignored.
List<AppListEntry> parseAppList(String appsJSON) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(appsJSON);
  } on FormatException catch (e) {
    throw ObtainiumError('${tr('invalidInput')}: ${e.message}');
  }
  if (decoded is Map<String, dynamic> && decoded['schemaVersion'] != null) {
    // Rejects lists made by a newer, incompatible version.
    ExportSchema.fromJson({'schemaVersion': decoded['schemaVersion']});
  }
  final appMaps = decoded is Map ? decoded['apps'] : decoded;
  if (appMaps is! List) throw ObtainiumError(tr('invalidInput'));
  final entries = <String, AppListEntry>{};
  for (final json in appMaps) {
    try {
      final app = appFromStoredJson(json as Map<String, dynamic>);
      if (!isValidAppId(app.id)) throw ObtainiumError(tr('invalidInput'));
      SourceProvider().getSource(app.url, overrideSource: app.overrideSource);
      entries.putIfAbsent(
        app.id,
        () => (
          app: app.copyWith(
            additionalSettings: _publishedSettings(app.additionalSettings),
          ),
          hash: sha256.convert(utf8.encode(_definitionOf(json))).toString(),
        ),
      );
    } catch (e) {
      AppLogger.warn(
        'Skipping invalid app list entry ${json is Map ? json['id'] : json}: $e',
      );
    }
  }
  return entries.values.toList();
}

/// Decides which entries of the [fetched] lists have to be applied to
/// [localApps]. [fetched] and [errors] are keyed by subscription URL.
///
/// An entry is applied when its own definition changed since the last sync, so
/// local edits and removals last until the publisher changes that entry. If
/// several lists contain an app, the first subscription wins.
({List<App> changed, List<AppListSubscription> subscriptions})
planSubscriptionSync(
  List<AppListSubscription> subscriptions,
  Map<String, List<AppListEntry>> fetched,
  Map<String, String> errors,
  Map<String, App> localApps,
) {
  final changed = <App>[];
  final claimed = <String>{};
  final knownIds = {for (final s in subscriptions) ...s.applied.keys};
  final applied = [for (final s in subscriptions) Map.of(s.applied)];
  for (var i = 0; i < subscriptions.length; i++) {
    final previous = subscriptions[i].applied;
    final entries = fetched[subscriptions[i].url];
    if (entries == null) {
      // Keep later lists from taking over apps while this one is unreachable.
      claimed.addAll(previous.keys);
      continue;
    }
    for (final (:app, :hash) in entries) {
      if (!claimed.add(app.id) || previous[app.id] == hash) continue;
      for (final other in applied) {
        other.remove(app.id);
      }
      applied[i][app.id] = hash;
      final local = localApps[app.id];
      final removedLocally =
          local == null &&
          !previous.containsKey(app.id) &&
          knownIds.contains(app.id);
      if (removedLocally ||
          (local != null &&
              _definitionOf(local.toJson()) == _definitionOf(app.toJson()))) {
        continue;
      }
      changed.add(app);
    }
  }
  return (
    changed: changed,
    subscriptions: [
      for (final (i, s) in subscriptions.indexed)
        AppListSubscription(
          url: s.url,
          applied: applied[i],
          lastSync: fetched.containsKey(s.url) ? DateTime.now() : s.lastSync,
          lastError: errors[s.url],
        ),
    ],
  );
}

/// Applies the subscribed definition [entry] on top of the [current] app, or
/// builds a new one. Device-local state is kept, but release details found
/// using a different source or settings are dropped: until the next check the
/// app counts as up to date instead of offering an outdated APK.
App applySubscribedApp(
  App entry, {
  App? current,
  String? deviceInstalledVersion,
}) {
  final sameSource =
      current != null &&
      current.url == entry.url &&
      current.overrideSource == entry.overrideSource;
  if (sameSource &&
      jsonEncode(_publishedSettings(current.additionalSettings)) ==
          jsonEncode(_publishedSettings(entry.additionalSettings))) {
    return current.copyWith(
      author: entry.author,
      name: entry.name,
      preferredApkIndex: entry.preferredApkIndex,
    );
  }
  final trackedVersion = current?.installedVersion;
  final keepTrackedVersion =
      trackedVersion != null &&
      (deviceInstalledVersion == null ||
          !installedVersionMatchingEnabled(entry.settings) ||
          trackedVersionMatchesInstalled(
            trackedVersion: trackedVersion,
            realInstalledVersion: deviceInstalledVersion,
          ));
  final installedVersion = keepTrackedVersion
      ? trackedVersion
      : deviceInstalledVersion;
  return App(
    id: entry.id,
    url: entry.url,
    author: entry.author,
    name: entry.name,
    installedVersion: installedVersion,
    latestVersion: installedVersion ?? tr('unknown'),
    apkUrls: installedVersion == null
        ? const [MapEntry('placeholder', 'placeholder')]
        : const [],
    preferredApkIndex: entry.preferredApkIndex,
    additionalSettings: {
      ...entry.additionalSettings,
      // Local credentials must not follow the app to a different source.
      if (sameSource)
        for (final e in current.additionalSettings.entries)
          if (e.key.endsWith('-creds')) e.key: e.value,
    },
    pinned: current?.pinned ?? false,
    disabled: current?.disabled ?? false,
    categories: current?.categories ?? const [],
    overrideSource: entry.overrideSource,
    updateHealthEnabled: current?.updateHealthEnabled ?? true,
  );
}
