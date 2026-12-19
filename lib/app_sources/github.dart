import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart';
import 'package:obtainium/utils/string_compare.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/update_health.dart';
import 'package:obtainium/utils/min_update_age.dart';
import 'package:obtainium/app_sources/github_actions.dart';

DateTime? newestAssetDateFromRelease(dynamic release) {
  if (release is! Map) return null;
  final allAssets = release['assets'] as List<dynamic>?;
  final filteredAssets = release['filteredAssets'] as List<dynamic>?;
  final assets = filteredAssets?.isNotEmpty == true
      ? filteredAssets
      : allAssets;
  final dates = assets
      ?.map((asset) {
        final updated = asset?['updated_at'] ?? asset?['created_at'];
        return updated is String ? DateTime.tryParse(updated) : null;
      })
      .whereType<DateTime>()
      .toList();
  if (dates == null || dates.isEmpty) return null;
  dates.sort((a, b) => b.compareTo(a));
  return dates.first;
}

bool isReleaseExcluded(
  dynamic release, {
  required bool includePrereleases,
  required bool includeDrafts,
}) =>
    (!includePrereleases && release['prerelease'] == true) ||
    (!includeDrafts && release['draft'] == true);

class GitHub extends AppSource {
  static const int _fallbackCacheSeconds = 3600;

  @override
  String get versionSourceStandardLabel => tr('releaseTag');

  GitHub({bool hostChanged = false}) {
    name = 'GitHub';
    hosts = ['github.com'];
    appIdInferIsOptional = true;
    showReleaseDateAsVersionToggle = true;
    supportsReleaseTitleVersionSource = true;
    this.hostChanged = hostChanged;
    allowIncludeZips = true;
    allowIncludeTarballs = true;
    canSearch = true;
    shareUpdateRequests = true;
  }

  @override
  List<GeneratedFormItem> get sourceConfigSettingFormItems => [
    GeneratedFormTextField(
      'github-creds',
      label: tr('githubPATLabel'),
      password: true,
      required: false,
      helpUrl:
          'https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens#creating-a-fine-grained-personal-access-token',
    ),
    GeneratedFormTextField(
      'GHReqPrefix',
      label: tr('GHReqPrefix'),
      hint: 'gh-proxy.com',
      required: false,
      additionalValidators: [
        (value) {
          try {
            if (value != null && Uri.parse(value).scheme.isNotEmpty) {
              throw true;
            }
            if (value != null) {
              Uri.parse('https://$value/api.github.com');
            }
          } catch (e) {
            return tr('invalidInput');
          }
          return null;
        },
      ],
      helpUrl: 'https://github.com/sky22333/hubproxy',
    ),
    GeneratedFormSwitch(
      'checkRepoRename',
      label: tr('repoRenamedCheck'),
      value: false,
    ),
  ];

  @override
  List<List<GeneratedFormItem>>
  get additionalSourceAppSpecificSettingFormItems => [
    if (!hostChanged) ...[
      [GeneratedFormHeader(label: tr('githubActionsOptions'))],
      [GeneratedFormSwitch('githubActionsEnabled',
          label: tr('githubActionsEnabled'), value: false)],
    ],
    [GeneratedFormHeader(label: tr('sectionReleaseOptions'))],
    [
      GeneratedFormSwitch(
        'includePrereleases',
        label: tr('includePrereleases'),
        value: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'includeDrafts',
        label: tr('includeDrafts'),
        value: false,
      ),
    ],
    AppSource.fallbackToOlderReleasesFormItem,
    [
      GeneratedFormTextField(
        'filterReleaseTitlesByRegEx',
        label: tr('filterReleaseTitlesByRegEx'),
        required: false,
        additionalValidators: [
          (value) {
            return regExValidator(value);
          },
        ],
      ),
    ],
    [
      GeneratedFormSwitch(
        'invertReleaseTitlesFilter',
        label: '${tr('invertRegEx')} (${tr('filterReleaseTitlesByRegEx')})',
        value: false,
      ),
    ],
    [
      GeneratedFormTextField(
        'filterReleaseNotesByRegEx',
        label: tr('filterReleaseNotesByRegEx'),
        required: false,
        additionalValidators: [
          (value) {
            return regExValidator(value);
          },
        ],
      ),
    ],
    [
      GeneratedFormSwitch(
        'invertReleaseNotesFilter',
        label: '${tr('invertRegEx')} (${tr('filterReleaseNotesByRegEx')})',
        value: false,
      ),
    ],
    [GeneratedFormSwitch('verifyLatestTag', label: tr('verifyLatestTag'))],
    [
      GeneratedFormDropdown(
        'sortMethodChoice',
        [
          MapEntry('date', tr('releaseDate')),
          MapEntry('smartname', tr('smartname')),
          MapEntry('none', tr('none')),
          MapEntry(
            'smartname-datefallback',
            '${tr('smartname')} x ${tr('releaseDate')}',
          ),
          MapEntry('name', tr('name')),
        ],
        label: tr('sortMethod'),
        value: 'date',
      ),
    ],
    [
      GeneratedFormSwitch(
        'useLatestAssetDateAsReleaseDate',
        label: tr('useLatestAssetDateAsReleaseDate'),
        value: false,
      ),
    ],
  ];

  @override
  List<GeneratedFormItem> get searchQuerySettingFormItems => [
    GeneratedFormTextField(
      'minStarCount',
      label: tr('minStarCount'),
      value: '0',
      additionalValidators: [
        (value) {
          try {
            int.parse(value ?? '0');
          } catch (e) {
            return tr('invalidInput');
          }
          return null;
        },
      ],
    ),
  ];

  @override
  Future<String?> tryInferringAppId(
    String standardUrl, {
    Map<String, dynamic> additionalSettings = const {},
  }) async {
    const possibleBuildGradleLocations = [
      '/app/build.gradle',
      'android/app/build.gradle',
      'src/app/build.gradle',
    ];
    for (var path in possibleBuildGradleLocations) {
      try {
        final res = await sourceRequest(
          '${await convertStandardUrlToAPIUrl(standardUrl, additionalSettings)}/contents/$path',
          additionalSettings,
        );
        if (res.statusCode == 200) {
          try {
            final body = jsonDecode(res.body);
            final trimmedLines = utf8
                .decode(
                  base64.decode(
                    body['content'].toString().split('\n').join(''),
                  ),
                )
                .split('\n')
                .map((e) => e.trim());
            var appIds = trimmedLines.where(
              (l) =>
                  l.startsWith('applicationId "') ||
                  l.startsWith('applicationId \''),
            );
            appIds = appIds.map((appId) {
              final parts = appId.split(
                appId.startsWith('applicationId "') ? '"' : '\'',
              );
              return parts.length > 1 ? parts[1] : '';
            });
            appIds = appIds
                .map((appId) {
                  if (appId.startsWith('\${') && appId.endsWith('}')) {
                    final varLine = trimmedLines
                        .where(
                          (l) => l.startsWith(
                            'def ${appId.substring(2, appId.length - 1)}',
                          ),
                        )
                        .firstOrNull;
                    if (varLine == null) return '';
                    final parts = varLine.split(
                      varLine.contains('"') ? '"' : '\'',
                    );
                    appId = parts.length > 1 ? parts[1] : '';
                  }
                  return appId;
                })
                .where((appId) => appId.isNotEmpty);
            if (appIds.length == 1) {
              return appIds.first;
            }
          } catch (err) {
            AppLogger.info(
              'Error parsing build.gradle from ${res.request?.url.toString() ?? standardUrl}: ${err.toString()}',
            );
          }
        }
      } catch (err) {
        AppLogger.info(
          'Failed to extract ID from build.gradle or APK: ${err.toString()}',
        );
      }
    }
    return null;
  }

  @override
  String sourceSpecificStandardizeURL(
    String url, {
    bool forSelection = false,
  }) => standardizeUrlWithRegex(
    url,
    subdomainPrefix: r'(www\.)?',
    pathPattern: r'/[^/]+/[^/]+',
  );

  @override
  Future<Map<String, String>?> getRequestHeaders(
    Map<String, dynamic> additionalSettings,
    String url, {
    bool forAPKDownload = false,
  }) async {
    if (Uri.tryParse(url)?.host.toLowerCase() == 'nightly.link') return null;
    // A request with skipAuth is retried without the configured token (e.g.
    // after the token was rejected for this repository); see #3211.
    final token = additionalSettings['skipAuth'] == true
        ? null
        : await getTokenIfAny(additionalSettings);
    final headers = <String, String>{};
    if (token != null && token.isNotEmpty) {
      headers[HttpHeaders.authorizationHeader] = 'Token $token';
    }
    if (forAPKDownload == true) {
      final path = Uri.tryParse(url)?.path ?? '';
      final isActionsArtifact =
          RegExp(r'/actions/artifacts/\d+/zip$').hasMatch(path);
      headers[HttpHeaders.acceptHeader] = isActionsArtifact
          ? 'application/vnd.github+json'
          : 'application/octet-stream';
    }
    if (headers.isNotEmpty) {
      return headers;
    } else {
      return null;
    }
  }

  Future<String?> getTokenIfAny(Map<String, dynamic> additionalSettings) async {
    final SettingsProvider settingsProvider = SettingsProvider();
    await settingsProvider.initializeSettings();
    final sourceConfig = await getSourceConfigValues(
      additionalSettings,
      settingsProvider,
    );
    String? creds = sourceConfig['github-creds'];
    if ((additionalSettings['GHReqPrefix'] as String? ?? '').isNotEmpty) {
      creds = null;
    }
    if (creds != null) {
      final userNameEndIndex = creds.indexOf(':');
      if (userNameEndIndex > 0) {
        creds = creds.substring(
          userNameEndIndex + 1,
        ); // For old username-included token inputs
      }
      return creds;
    } else {
      return null;
    }
  }

  @override
  Future<String?> getSourceNote() async {
    if (!hostChanged && (await getTokenIfAny({})) == null) {
      return '${tr('githubSourceNote')} ${hostChanged ? tr('addInfoBelow') : tr('addInfoInSettings')}';
    }
    return null;
  }

  @override
  Future<String> generalReqPrefetchModifier(
    String reqUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    if (Uri.tryParse(reqUrl)?.host.toLowerCase() == 'nightly.link') {
      return reqUrl;
    }
    if ((additionalSettings['GHReqPrefix'] as String? ?? '').isNotEmpty) {
      final uri = Uri.parse(reqUrl);
      return 'https://${additionalSettings['GHReqPrefix']}/${uri.toString().substring('https://'.length)}';
    }
    return reqUrl;
  }

  Future<String> getAPIHost(Map<String, dynamic> additionalSettings) async {
    final host = hosts.isNotEmpty ? hosts[0] : 'github.com';
    if (host == 'github.com' || host == 'www.github.com') {
      return 'https://api.github.com';
    }
    return 'https://$host/api/v3';
  }

  /// Whether [res] is a 401/403 whose JSON body says the configured token is
  /// the problem (e.g. "Resource not accessible by personal access token").
  static bool _isAuthRejection(Response res) {
    if (res.statusCode != 401 && res.statusCode != 403) return false;
    try {
      final message = (jsonDecode(res.body)['message'] as String? ?? '')
          .toLowerCase();
      return message.contains('access token') ||
          message.contains('bad credentials');
    } catch (_) {
      return false;
    }
  }

  /// Runs [url] through [sourceRequest], retrying without the configured
  /// token when GitHub rejects the authenticated request (a token that is not
  /// authorized for this repository must not block updates of public repos).
  Future<Response> _sourceRequestWithAuthFallback(
    String url,
    Map<String, dynamic> additionalSettings,
  ) async {
    var res = await sourceRequest(url, additionalSettings);
    if (_isAuthRejection(res)) {
      AppLogger.info(
        'GitHub request for $url rejected due to token access, retrying without token.',
      );
      res = await sourceRequest(
        url,
        Map<String, dynamic>.from(additionalSettings)..['skipAuth'] = true,
      );
    }
    return res;
  }

  Future<String> convertStandardUrlToAPIUrl(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async =>
      '${await getAPIHost(additionalSettings)}/repos${standardUrl.substring('https://${hosts[0]}'.length)}';

  Future<GitHubActionsApi> actionsApi(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    late final GitHubActionsApi api;
    bool anonymous = false;
    api = GitHubActionsApi(
      await convertStandardUrlToAPIUrl(standardUrl, additionalSettings),
      (url) async {
        var res = await sourceRequest(
          url,
          anonymous
              ? (Map<String, dynamic>.from(additionalSettings)
                  ..['skipAuth'] = true)
              : additionalSettings,
        );
        if (!anonymous && _isAuthRejection(res)) {
          anonymous = true;
          api.usedAnonymousFallback = true;
          res = await sourceRequest(
            url, Map<String, dynamic>.from(additionalSettings)
                ..['skipAuth'] = true);
        }
        if (res.statusCode != 200) {
          try {
            githubErrorCheck(res);
          } on RateLimitError catch (err) {
            throw GitHubActionsRateLimitError(err.remainingMinutes);
          }
        }
        return res;
      },
    );
    return api;
  }

  static String nightlyActionsArtifactUrl(String standardUrl, int id) =>
      'https://nightly.link${Uri.parse(standardUrl).path}/actions/artifacts/$id.zip';

  Future<String> actionsArtifactUrl(
    String standardUrl,
    Map<String, dynamic> settings,
    GitHubActionsApi api,
    int id,
  ) async {
    final token = await getTokenIfAny(settings);
    if (token?.isNotEmpty == true && !api.usedAnonymousFallback) {
      return '${api.repoApiUrl}/actions/artifacts/$id/zip';
    }
    return nightlyActionsArtifactUrl(standardUrl, id);
  }

  static bool actionsEnabledFor(AppSource? source, Map<String, dynamic> settings) =>
      source is GitHub && !source.hostChanged &&
      settings['githubActionsEnabled'] == true;

  /// Keep the full form state while hiding release-only sections. Never mutate
  /// shared source objects or discard the user's release configuration.
  static List<List<GeneratedFormItem>> visibleActionsFormItems(
      List<List<GeneratedFormItem>> rows, AppSource? source,
      Map<String, dynamic> settings) {
    if (!actionsEnabledFor(source, settings)) return rows;
    final hidden = {
      tr('sectionReleaseOptions'), tr('sectionApkSelection'),
      tr('sectionVersion'),
    };
    var skip = false;
    return rows.where((row) {
      if (row.isNotEmpty && row.first is GeneratedFormHeader) {
        skip = hidden.contains(row.first.label);
      }
      return !skip;
    }).toList();
  }

  static const awaitingReleaseSetting = '_githubActionsAwaitingRelease';
  static const installedRunSetting = '_githubActionsInstalledRun';
  static const _releaseBackup = 'githubActionsReleaseVersion';

  static String actionsSelection(App app, Map<String, dynamic> settings) {
    final useText = settings['githubActionsUploadUseText'] == true;
    final location = settings['githubActionsApkLocation'] ?? 'anywhere';
    return jsonEncode([
      app.id, app.url,
      settings['githubActionsWorkflow'], settings['githubActionsBranch'],
      githubActionsSelectedEvents(settings).toList()..sort(),
      useText,
      settings[useText ? 'githubActionsUploadPattern' : 'githubActionsArtifactName'],
      location, settings['githubActionsApkPattern'] ?? '',
      if (location == 'nested') settings['githubActionsZipPattern'] ?? '',
    ]);
  }

  static void normalizeActionsVersion(
    AppSource? source,
    Map<String, dynamic> settings, {
    bool entering = false,
  }) {
    if (source is! GitHub || !actionsEnabledFor(source, settings)) return;
    final capabilities = source.versionCapabilities;
    if (entering || settings[_releaseBackup] is! Map) {
      final release = Map<String, dynamic>.from(settings);
      if (!entering && release.containsKey('githubActionsRelease_versionDetection')) {
        release.remove(versionSourceSetting);
        release.remove(installedVersionMatchSetting);
        for (final key in const [
          versionDetectionSetting,
          useVersionCodeAsOSVersionSetting,
          'releaseDateAsVersion',
        ]) {
          release[key] = settings['githubActionsRelease_$key'];
        }
      }
      final plan = resolveVersionPlan(capabilities, release);
      settings[_releaseBackup] = {
        versionSourceSetting: plan.source.name,
        installedVersionMatchSetting: plan.matchChoice.name,
        'versionExtractionRegEx': release['versionExtractionRegEx'] ?? '',
        if (release.containsKey(autoDisabledSettingNoticesSetting))
          autoDisabledSettingNoticesSetting: autoDisabledSettingNotices(release),
      };
    }
    settings.remove(autoDisabledSettingNoticesSetting);
    settings['versionExtractionRegEx'] = '';
    syncVersionSourceSettings(settings, VersionSource.source, capabilities);
    setInstalledVersionMatch(settings, InstalledVersionMatch.off);
    for (final key in versionUiOnlySettingKeys) {
      settings.remove(key);
    }
  }

  static Map<String, dynamic> mergeActionsFormValues(
    AppSource? source,
    Map<String, dynamic> previous,
    Map<String, dynamic> values,
  ) {
    if (source is! GitHub || source.hostChanged) return values;
    final merged = <String, dynamic>{...previous, ...values};
    final wasEnabled = actionsEnabledFor(source, previous);
    if (actionsEnabledFor(source, merged)) {
      normalizeActionsVersion(source, merged, entering: !wasEnabled);
    } else if (wasEnabled) {
      final saved = Map<String, dynamic>.from(previous);
      normalizeActionsVersion(source, saved);
      final backup = saved[_releaseBackup] as Map;
      for (final key in const [
        versionSourceSetting,
        installedVersionMatchSetting,
        'versionExtractionRegEx',
        autoDisabledSettingNoticesSetting,
      ]) {
        if (backup.containsKey(key)) merged[key] = backup[key];
      }
      final capabilities = source.versionCapabilities;
      syncVersionSourceSettings(
        merged,
        resolveVersionSource(capabilities, merged),
        capabilities,
      );
      setInstalledVersionMatch(
        merged,
        installedVersionMatchOf(TypedSettings(merged)),
      );
      seedVersionUiValues(merged, capabilities);
    }
    return merged;
  }

  static bool hasActionsConfiguration(Map<String, dynamic> settings) {
    final hasSource = ['githubActionsBranch', 'githubActionsWorkflow']
        .every((key) => (settings[key] as String? ?? '').trim().isNotEmpty);
    if (!hasSource) return false;
    return settings['githubActionsUploadUseText'] == true
        ? (settings['githubActionsUploadPattern']?.toString() ?? '').trim().isNotEmpty
        : (settings['githubActionsArtifactName']?.toString() ?? '').trim().isNotEmpty;
  }

  Future<APKDetails> _fetchActionsDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    if (!hasActionsConfiguration(additionalSettings)) {
      throw ObtainiumError(tr('githubActionsMissingConfiguration'));
    }
    final api = await actionsApi(standardUrl, additionalSettings);
    final build = await api.latestBuild(
      workflow: additionalSettings['githubActionsWorkflow'],
      branch: additionalSettings['githubActionsBranch'],
      artifactName: additionalSettings['githubActionsArtifactName']?.toString() ?? '',
      uploadUseText: additionalSettings['githubActionsUploadUseText'] == true,
      uploadPattern: additionalSettings['githubActionsUploadPattern']?.toString() ?? '',
      allowedEvents: githubActionsSelectedEvents(additionalSettings),
    );
    if (build == null) throw ObtainiumError(tr('githubActionsNoArtifacts'));
    final artifact = build.artifacts.single;
    final id = (artifact['id'] as num).toInt();
    final url = await actionsArtifactUrl(
      standardUrl, additionalSettings, api, id,
    );
    final selected = MapEntry('${artifact['name']}.zip', url);
    return APKDetails(
      build.version, [selected], getAppNames(standardUrl),
      releaseDate: build.date, releaseUrl: build.run['html_url'] as String?,
      allAssetUrls: [selected],
    );
  }

  /// Checks if the repository has been renamed or transferred.
  ///
  /// This method explicitly disables automatic redirect following to detect when
  /// GitHub returns a redirect (indicating the repository has moved). A redirect
  /// from the GitHub API for a repository endpoint definitively indicates that
  /// the repository has been renamed or transferred to a different owner.
  ///
  /// Throws [RepositoryRenamedError] if a redirect is detected. Returns the
  /// repository JSON when the request succeeds, so callers can reuse it.
  Future<Map<String, dynamic>?> checkForRepositoryRename(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
    Map<String, String> sourceConfigSettingValues,
  ) async {
    if (sourceConfigSettingValues['checkRepoRename'] != 'true') {
      return null;
    }
    final uri = Uri.tryParse(standardUrl);
    final host = uri?.host.toLowerCase() ?? '';
    // Guard against non-GitHub URLs
    if (host != hosts[0] && host != 'www.${hosts[0]}') {
      return null;
    }
    final apiUrl = await convertStandardUrlToAPIUrl(
      standardUrl,
      additionalSettings,
    );
    final Response res = await sourceRequest(
      apiUrl,
      additionalSettings,
      followRedirects: false,
    );
    if (res.statusCode >= 300 && res.statusCode < 400) {
      final String? location =
          res.headers[HttpHeaders.locationHeader.toLowerCase()];
      if (location != null) {
        final Response res2 = await sourceRequest(
          location,
          additionalSettings,
          followRedirects: false,
        );
        String? newUrl;
        try {
          newUrl = jsonDecode(res2.body)['html_url'];
        } catch (e) {
          AppLogger.info(
            'Failed to parse redirect response for repo rename: ${e.toString()}',
          );
        }
        if (newUrl != null) {
          throw RepositoryRenamedError(standardUrl, newUrl);
        }
      }
      return null;
    }
    return _decodeRepoInfo(res);
  }

  static Map<String, dynamic>? _decodeRepoInfo(Response res) {
    if (res.statusCode != 200) return null;
    try {
      final dynamic decoded = jsonDecode(res.body);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (e) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _fetchRepoInfoQuietly(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    try {
      final Response res = await _sourceRequestWithAuthFallback(
        await convertStandardUrlToAPIUrl(standardUrl, additionalSettings),
        additionalSettings,
      );
      return _decodeRepoInfo(res);
    } catch (e) {
      AppLogger.info('Failed to fetch repo info: ${e.toString()}');
      return null;
    }
  }

  @override
  String? changeLogPageFromStandardUrl(String standardUrl) =>
      '$standardUrl/releases';

  List<dynamic> _findReleaseAssetUrls(
    dynamic release,
    bool includeZips,
    bool includeTarballs,
    Map<String, String> sourceConfigSettingValues,
  ) =>
      (release['assets'] as List<dynamic>?)?.map((e) {
        final name = e['name'].toString();
        var url =
            !AppSource.isApkOrContainerFile(
              name,
              includeArchives: includeZips,
              includeTarballs: includeTarballs,
            )
            ? (e['browser_download_url'] ?? e['url'])
            : (e['url'] ?? e['browser_download_url']);
        url = undoGHProxyMod(url, sourceConfigSettingValues);
        e['final_url'] = (e['name'] != null) && (url != null)
            ? MapEntry(e['name'] as String, url as String)
            : const MapEntry('', '');
        return e;
      }).toList() ??
      [];

  DateTime? _getPublishDateFromRelease(dynamic rel) {
    final pub = rel?['published_at'];
    if (pub is String) return DateTime.tryParse(pub);
    final commitCreated = rel?['commit']?['created'];
    if (commitCreated is String) return DateTime.tryParse(commitCreated);
    return null;
  }

  DateTime? _getNewestAssetDateFromRelease(dynamic rel) =>
      newestAssetDateFromRelease(rel);

  DateTime? _getReleaseDateFromRelease(dynamic rel, bool useAssetDate) =>
      !useAssetDate
      ? _getPublishDateFromRelease(rel)
      : _getNewestAssetDateFromRelease(rel);

  void _sortGitHubReleases(
    List<dynamic> releases,
    String sortMethod,
    bool useLatestAssetDateAsReleaseDate,
  ) {
    if (sortMethod == 'none') return;

    // Precompute dates and (for smartname/name sorts) per-release format
    // sets once. Memoization in findStandardFormatsForVersion already handles
    // the per-version cache; we still precompute here so the sort comparator
    // only performs O(1) lookups instead of O(n) per comparison.
    final isDateOnly = sortMethod == 'date';
    final Map<dynamic, DateTime?> dates = {};
    final Map<dynamic, Set<String>> formats = {};
    if (!isDateOnly) {
      for (final r in releases) {
        if (r == null) continue;
        final name = (r['tag_name'] ?? r['name'])?.toString() ?? '';
        formats[r] = findStandardFormatsForVersion(name, strict: false);
      }
    }

    releases.sort((a, b) {
      if (a == null) return -1;
      if (b == null) return 1;

      if (isDateOnly) {
        final dateA = dates.putIfAbsent(
          a,
          () => _getReleaseDateFromRelease(a, useLatestAssetDateAsReleaseDate),
        );
        final dateB = dates.putIfAbsent(
          b,
          () => _getReleaseDateFromRelease(b, useLatestAssetDateAsReleaseDate),
        );
        return (dateA ?? DateTime(0)).compareTo(dateB ?? DateTime(0));
      }

      final nameA = a['tag_name'] ?? a['name'];
      final nameB = b['tag_name'] ?? b['name'];
      final stdFormats = formats[a]!.intersection(formats[b]!);

      if (sortMethod == 'smartname-datefallback' && stdFormats.isEmpty) {
        final dateA = _getReleaseDateFromRelease(
          a,
          useLatestAssetDateAsReleaseDate,
        );
        final dateB = _getReleaseDateFromRelease(
          b,
          useLatestAssetDateAsReleaseDate,
        );
        return (dateA ?? DateTime(0)).compareTo(dateB ?? DateTime(0));
      }

      if (sortMethod != 'name' && stdFormats.isNotEmpty) {
        final sortedFormats = stdFormats.toList()
          ..sort((x, y) => y.length.compareTo(x.length));
        final regCache = <String, RegExp>{};
        final reg = regCache.putIfAbsent(
          sortedFormats.first,
          () => RegExp(sortedFormats.first),
        );
        final matchA = reg.firstMatch(nameA);
        final matchB = reg.firstMatch(nameB);
        if (matchA == null || matchB == null) {
          return compareAlphaNumeric(nameA as String, nameB as String);
        }
        return compareAlphaNumeric(
          (nameA as String).substring(matchA.start, matchA.end),
          (nameB as String).substring(matchB.start, matchB.end),
        );
      }

      return compareAlphaNumeric(nameA as String, nameB as String);
    });
  }

  void _positionLatestRelease(List<dynamic> releases, dynamic latestRelease) {
    if (latestRelease == null ||
        (latestRelease['tag_name'] ?? latestRelease['name']) == null ||
        releases.isEmpty ||
        (latestRelease['tag_name'] ?? latestRelease['name']) ==
            (releases[releases.length - 1]['tag_name'] ??
                releases[releases.length - 1]['name'])) {
      return;
    }
    final ind = releases.indexWhere(
      (element) =>
          (latestRelease['tag_name'] ?? latestRelease['name']) ==
          (element['tag_name'] ?? element['name']),
    );
    if (ind >= 0) {
      releases.add(releases.removeAt(ind));
    }
  }

  dynamic _selectGitHubTargetRelease({
    required List<dynamic> releases,
    required bool fallbackToOlderReleases,
    required bool includePrereleases,
    required String? regexFilter,
    required String? regexNotesFilter,
    required bool includeZips,
    required bool includeTarballs,
    required bool useLatestAssetDateAsReleaseDate,
    required int minAgeDays,
    required Map<String, dynamic> additionalSettings,
    required Map<String, String> sourceConfigSettingValues,
  }) {
    var releaseSkipped = 0;
    var userFilteredOut = 0;
    final titleRegex = regexFilter != null ? RegExp(regexFilter) : null;
    final notesRegex = regexNotesFilter != null
        ? RegExp(regexNotesFilter)
        : null;
    final bool invertTitleFilter =
        additionalSettings['invertReleaseTitlesFilter'] == true;
    final bool invertNotesFilter =
        additionalSettings['invertReleaseNotesFilter'] == true;
    for (int i = 0; i < releases.length; i++) {
      if (!fallbackToOlderReleases && i > releaseSkipped) break;
      if (isReleaseExcluded(
        releases[i],
        includePrereleases: includePrereleases,
        includeDrafts: additionalSettings['includeDrafts'] == true,
      )) {
        releaseSkipped++;
        continue;
      }
      var nameToFilter = releases[i]['name'] as String?;
      if (nameToFilter == null || nameToFilter.trim().isEmpty) {
        nameToFilter = releases[i]['tag_name']?.toString() ?? '';
      }
      if (titleRegex != null &&
          !passesRegExFilter(
            titleRegex,
            nameToFilter.trim(),
            invert: invertTitleFilter,
          )) {
        userFilteredOut++;
        continue;
      }
      if (notesRegex != null &&
          !passesRegExFilter(
            notesRegex,
            ((releases[i]['body'] as String?) ?? '').trim(),
            invert: invertNotesFilter,
          )) {
        userFilteredOut++;
        continue;
      }
      if (isReleaseTooYoung(
        _getReleaseDateFromRelease(
          releases[i],
          useLatestAssetDateAsReleaseDate,
        ),
        minAgeDays,
      )) {
        releaseSkipped++;
        continue;
      }
      final allAssetsWithUrls = _findReleaseAssetUrls(
        releases[i],
        includeZips,
        includeTarballs,
        sourceConfigSettingValues,
      );
      final List<MapEntry<String, String>> allAssetUrls = allAssetsWithUrls
          .map((e) => e['final_url'] as MapEntry<String, String>)
          .toList();
      final apkAssetsWithUrls = allAssetsWithUrls.where((element) {
        final name = (element['final_url'] as MapEntry<String, String>).key;
        return AppSource.isApkOrContainerFile(
          name,
          includeArchives: includeZips,
          includeTarballs: includeTarballs,
        );
      }).toList();

      final filteredApkUrls = filterApks(
        apkAssetsWithUrls
            .map((e) => e['final_url'] as MapEntry<String, String>)
            .toList(),
        additionalSettings['apkFilterRegEx'],
        additionalSettings['invertAPKFilter'],
      );
      final filteredApks = apkAssetsWithUrls
          .where(
            (e) => filteredApkUrls
                .where(
                  (e2) =>
                      e2.key ==
                      (e['final_url'] as MapEntry<String, String>).key,
                )
                .isNotEmpty,
          )
          .toList();

      if (filteredApks.isEmpty && additionalSettings['trackOnly'] != true) {
        userFilteredOut++;
        continue;
      }
      final targetRelease = releases[i];
      targetRelease['apkUrls'] = filteredApkUrls;
      targetRelease['filteredAssets'] = filteredApks;
      targetRelease['version'] =
          resolveVersionSource(versionCapabilities, additionalSettings) ==
              VersionSource.releaseTitle
          ? nameToFilter
          : targetRelease['tag_name'] ?? targetRelease['name'];
      if (targetRelease['tarball_url'] != null) {
        allAssetUrls.add(
          MapEntry(
            (targetRelease['version'] ?? 'source') + '.tar.gz',
            undoGHProxyMod(
              targetRelease['tarball_url'],
              sourceConfigSettingValues,
            ),
          ),
        );
      }
      if (targetRelease['zipball_url'] != null) {
        allAssetUrls.add(
          MapEntry(
            (targetRelease['version'] ?? 'source') + '.zip',
            undoGHProxyMod(
              targetRelease['zipball_url'],
              sourceConfigSettingValues,
            ),
          ),
        );
      }
      targetRelease['allAssetUrls'] = allAssetUrls;
      targetRelease['newerReleasesFilteredOut'] = userFilteredOut;
      return targetRelease;
    }
    return null;
  }

  /// Fetches and parses GitHub releases, applying sort/filter/prelease settings,
  /// then resolves the best matching release to an [APKDetails] result.
  Future<APKDetails> _fetchReleaseDetails(
    String requestUrl,
    String standardUrl,
    Map<String, dynamic> additionalSettings, {
    Function(Response)? onHttpErrorCode,
    Future<List<dynamic>> Function(String requestUrl)? releaseListLoader,
  }) async {
    final SettingsProvider settingsProvider = SettingsProvider();
    await settingsProvider.initializeSettings();
    final sourceConfigSettingValues = await getSourceConfigValues(
      additionalSettings,
      settingsProvider,
    );
    Map<String, dynamic>? repoInfo = await checkForRepositoryRename(
      standardUrl,
      additionalSettings,
      sourceConfigSettingValues,
    );
    if (repoInfo == null &&
        !hostChanged &&
        resolveUpdateHealthConfig(
          additionalSettings,
          settingsProvider,
        ).archivedEnabled) {
      repoInfo = await _fetchRepoInfoQuietly(standardUrl, additionalSettings);
    }
    final bool? isArchived = repoInfo == null
        ? null
        : (repoInfo['archived'] == true || repoInfo['disabled'] == true);
    final bool includePrereleases =
        additionalSettings['includePrereleases'] == true;
    final bool fallbackToOlderReleases =
        additionalSettings['fallbackToOlderReleases'] == true;
    final String? regexFilter =
        (additionalSettings['filterReleaseTitlesByRegEx'] as String?)
                ?.isNotEmpty ==
            true
        ? additionalSettings['filterReleaseTitlesByRegEx']
        : null;
    final String? regexNotesFilter =
        (additionalSettings['filterReleaseNotesByRegEx'] as String?)
                ?.isNotEmpty ==
            true
        ? additionalSettings['filterReleaseNotesByRegEx']
        : null;
    final bool verifyLatestTag = additionalSettings['verifyLatestTag'] == true;
    final bool useLatestAssetDateAsReleaseDate =
        additionalSettings['useLatestAssetDateAsReleaseDate'] == true;
    final String sortMethod =
        additionalSettings['sortMethodChoice'] ?? 'smartname-datefallback';
    final bool includeZips = additionalSettings['includeZips'] == true;
    final bool includeTarballs = additionalSettings['includeTarballs'] == true;
    final int minAgeDays = await effectiveMinUpdateAgeDays(additionalSettings);
    dynamic latestRelease;
    if (verifyLatestTag) {
      final uri = Uri.parse(requestUrl);
      final latestUrl = uri.replace(query: null, path: '${uri.path}/latest');
      final Response res = await _sourceRequestWithAuthFallback(
        latestUrl.toString(),
        additionalSettings,
      );
      if (res.statusCode != 200) {
        if (onHttpErrorCode != null) {
          onHttpErrorCode(res);
        }
        throw getObtainiumHttpError(res);
      }
      latestRelease = jsonDecode(res.body);
    }
    final Response? res = releaseListLoader == null
        ? await _sourceRequestWithAuthFallback(requestUrl, additionalSettings)
        : null;
    final List<dynamic> decoded;
    if (releaseListLoader != null) {
      decoded = await releaseListLoader(requestUrl);
    } else if (res!.statusCode == 200) {
      final body = jsonDecode(res.body);
      if (body is! List) {
        throw NoReleasesError();
      }
      decoded = body;
    } else {
      if (onHttpErrorCode != null) {
        onHttpErrorCode(res);
      }
      throw getObtainiumHttpError(res);
    }
    var releases = decoded;
    if (latestRelease != null) {
      final latestTag = latestRelease['tag_name'] ?? latestRelease['name'];
      if (releases
          .where(
            (element) => (element['tag_name'] ?? element['name']) == latestTag,
          )
          .isEmpty) {
        releases = [latestRelease, ...releases];
      }
    }

    if (sortMethod == 'none') {
      releases = releases.reversed.toList();
    } else {
      _sortGitHubReleases(
        releases,
        sortMethod,
        useLatestAssetDateAsReleaseDate,
      );
    }
    _positionLatestRelease(releases, latestRelease);
    releases = releases.reversed.toList();
    dynamic targetRelease;
    // Prefer an eligible release; if none is old enough, fall back to the
    // newest so the caller can suppress it until it ages.
    for (final int age in minAgeDays > 0 ? [minAgeDays, 0] : [0]) {
      targetRelease = _selectGitHubTargetRelease(
        releases: releases,
        fallbackToOlderReleases: fallbackToOlderReleases,
        includePrereleases: includePrereleases,
        regexFilter: regexFilter,
        regexNotesFilter: regexNotesFilter,
        includeZips: includeZips,
        includeTarballs: includeTarballs,
        useLatestAssetDateAsReleaseDate: useLatestAssetDateAsReleaseDate,
        minAgeDays: age,
        additionalSettings: additionalSettings,
        sourceConfigSettingValues: sourceConfigSettingValues,
      );
      if (targetRelease != null) break;
    }
    if (targetRelease == null) {
      throw NoReleasesError();
    }
    final String? version = targetRelease['version'];
    final DateTime? releaseDate = _getReleaseDateFromRelease(
      targetRelease,
      useLatestAssetDateAsReleaseDate,
    );
    if (version == null || version.isEmpty) {
      throw NoVersionError();
    }
    final changeLog = (targetRelease['body'] ?? '').toString();
    return APKDetails(
      version,
      targetRelease['apkUrls'] as List<MapEntry<String, String>>,
      getAppNames(standardUrl),
      releaseDate: releaseDate,
      changeLog: changeLog.isEmpty ? null : changeLog,
      releaseUrl: targetRelease['html_url'] as String?,
      allAssetUrls:
          targetRelease['allAssetUrls'] as List<MapEntry<String, String>>,
      isArchived: isArchived,
      newerReleasesFilteredOut:
          targetRelease['newerReleasesFilteredOut'] as int?,
    );
  }

  Future<APKDetails> fetchReleaseDetailsWithTagFallback(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
    Future<String> Function(bool) reqUrlGenerator,
    dynamic Function(Response)? onHttpErrorCode, {
    Future<List<dynamic>> Function(String requestUrl)? releaseListLoader,
  }) async {
    try {
      return await _fetchReleaseDetails(
        await reqUrlGenerator(false),
        standardUrl,
        additionalSettings,
        onHttpErrorCode: onHttpErrorCode,
        releaseListLoader: releaseListLoader,
      );
    } catch (err) {
      if (err is NoReleasesError && additionalSettings['trackOnly'] == true) {
        return await _fetchReleaseDetails(
          await reqUrlGenerator(true),
          standardUrl,
          additionalSettings,
          onHttpErrorCode: onHttpErrorCode,
          releaseListLoader: releaseListLoader,
        );
      } else {
        rethrowOrWrapError(err);
      }
    }
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    try {
      if (!hostChanged && additionalSettings['githubActionsEnabled'] == true) {
        return await _fetchActionsDetails(standardUrl, additionalSettings);
      }
      return await fetchReleaseDetailsWithTagFallback(
        standardUrl,
        additionalSettings,
        (bool useTagUrl) async {
          return '${await convertStandardUrlToAPIUrl(standardUrl, additionalSettings)}/${useTagUrl ? 'tags' : 'releases'}?per_page=100';
        },
        (Response res) {
          githubErrorCheck(res);
        },
      );
    } catch (e) {
      rethrowOrWrapError(e);
    }
  }

  AppNames getAppNames(String standardUrl) {
    final String temp = standardUrl.substring(standardUrl.indexOf('://') + 3);
    final pathStart = temp.indexOf('/');
    if (pathStart < 0) throw InvalidURLError(name);
    final List<String> names = temp.substring(pathStart + 1).split('/');
    if (names.isEmpty || names[0].isEmpty) throw InvalidURLError(name);
    return AppNames(names[0], names.sublist(1).join('/'));
  }

  Future<Map<String, List<String>>> searchCommon(
    String query,
    String requestUrl,
    String rootProp, {
    Function(Response)? onHttpErrorCode,
    Map<String, dynamic> querySettings = const {},
    Map<String, dynamic> additionalSettings = const {},
  }) async {
    final Response res = await sourceRequest(requestUrl, additionalSettings);
    if (res.statusCode == 200) {
      final int minStarCount =
          int.tryParse(querySettings['minStarCount']?.toString() ?? '') ?? 0;
      final Map<String, List<String>> urlsWithDescriptions = {};
      for (var e in (jsonDecode(res.body)[rootProp] as List<dynamic>)) {
        if ((e['stargazers_count'] ?? e['stars_count'] ?? 0) >= minStarCount) {
          urlsWithDescriptions.addAll({
            e['html_url'] as String: [
              e['full_name'] as String,
              ((e['archived'] == true ? '[ARCHIVED] ' : '') +
                  (e['description'] != null
                      ? e['description'] as String
                      : tr('noDescription'))),
            ],
          });
        }
      }
      return urlsWithDescriptions;
    } else {
      if (onHttpErrorCode != null) {
        onHttpErrorCode(res);
      }
      throw getObtainiumHttpError(res);
    }
  }

  String undoGHProxyMod(
    String reqUrl,
    Map<String, String> sourceConfigSettingValues,
  ) {
    final ghReqPrefix = sourceConfigSettingValues['GHReqPrefix'];
    if (ghReqPrefix == null || ghReqPrefix.isEmpty) return reqUrl;
    final prefix = 'https://$ghReqPrefix/';
    return reqUrl.startsWith(prefix) ? reqUrl.substring(prefix.length) : reqUrl;
  }

  @override
  Future<Map<String, List<String>>> search(
    String query, {
    Map<String, dynamic> querySettings = const {},
  }) async {
    final sp = SettingsProvider();
    await sp.initializeSettings();
    final sourceConfigSettingValues = await getSourceConfigValues({}, sp);
    final results = await searchCommon(
      query,
      '${await getAPIHost({})}/search/repositories?q=${Uri.encodeQueryComponent(query)}&per_page=100',
      'items',
      onHttpErrorCode: (Response res) {
        githubErrorCheck(res);
      },
      querySettings: querySettings,
    );
    if ((sourceConfigSettingValues['GHReqPrefix'] ?? '').isNotEmpty) {
      final Map<String, List<String>> results2 = {};
      results.forEach((k, v) {
        results2[undoGHProxyMod(k, sourceConfigSettingValues)] = v;
      });
      return results2;
    } else {
      return results;
    }
  }

  void rateLimitErrorCheck(Response res) {
    if (res.headers['x-ratelimit-remaining'] == '0') {
      final now = DateTime.now();
      final resetEpochSeconds =
          int.tryParse(res.headers['x-ratelimit-reset'] ?? '') ??
          now.millisecondsSinceEpoch ~/ 1000 + _fallbackCacheSeconds;
      final nowSeconds = now.millisecondsSinceEpoch ~/ 1000;
      final remainingMinutes = ((resetEpochSeconds - nowSeconds) / 60)
          .ceil()
          .clamp(0, 9999);
      throw RateLimitError(remainingMinutes);
    }
  }

  /// Throws the actual GitHub error for failed API responses: rate limits
  /// (when the headers say so) and auth problems (e.g. a token that is not
  /// authorized for this repository), which the generic handler would
  /// otherwise mislabel as a rate limit (see #3211).
  void githubErrorCheck(Response res) {
    rateLimitErrorCheck(res);
    if (res.statusCode == 401 || res.statusCode == 403) {
      String? message;
      try {
        message = (jsonDecode(res.body)['message'] as String?)?.trim();
      } catch (_) {
        // Not a JSON error body; fall through to the generic handler.
        message = null;
      }
      if (message != null &&
          message.isNotEmpty &&
          !message.toLowerCase().contains('rate limit')) {
        throw ObtainiumError(message);
      }
    }
  }
}
