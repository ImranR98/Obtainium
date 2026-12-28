// AppSource — abstract base class for all app sources.

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;

import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/services/apk_filter_service.dart';
import 'package:obtainium/services/host_request_gate.dart';
import 'package:obtainium/services/http_service.dart';
import 'package:obtainium/services/version_service.dart';
import 'package:obtainium/utils/signing_cert_utils.dart';
import 'package:obtainium/utils/update_health.dart';
import 'package:obtainium/utils/string_utils.dart';
import 'package:obtainium/utils/url_utils.dart';

// ========================================================================
// AppSource — abstract base class for all app sources.
// ========================================================================

/// Options (in days) for the minimum-age-for-updates setting. Zero disables
/// the delay; the empty string means "use the global default" for per-app
/// overrides.
const List<int> minimumUpdateAgeOptions = [0, 1, 2, 3, 5, 7, 14, 30];

class SourceSearchProfile {
  final String id;
  final String name;
  final Map<String, dynamic> querySettings;
  final Map<String, dynamic> appSettings;

  const SourceSearchProfile({
    required this.id,
    required this.name,
    this.querySettings = const {},
    this.appSettings = const {},
  });
}

abstract class AppSource {
  List<String> hosts = [];
  List<String> trustedApkHosts = [];
  bool hostChanged = false;
  bool hostIdenticalDespiteAnyChange = false;
  late String name;
  bool enforceTrackOnly = false;
  bool changeLogIfAnyIsMarkDown = true;
  bool changeLogPageIsStandardUrl = false;
  bool appIdInferIsOptional = false;
  bool inferAppIdFromUrlPath = false;
  bool inferAppIdEvenWhenTrackOnly = false;
  bool allowSubDomains = false;
  bool naiveStandardVersionDetection = false;
  bool allowOverride = true;
  bool neverAutoSelect = false;
  bool showReleaseDateAsVersionToggle = false;
  bool supportsReleaseTitleVersionSource = false;
  bool nativeVersionCodeMatching = false;
  bool versionDetectionDisallowed = false;
  bool suppressStandardVersionExtraction = false;
  List<String> excludeCommonSettingKeys = [];
  bool urlsAlwaysHaveExtension = false;
  bool allowInsecureRedirects = false;
  bool allowIncludeZips = false;
  bool allowIncludeTarballs = false;
  bool enableHostRequestGate = false;
  bool shareUpdateRequests = false;
  int maxConcurrentRequestsPerHost = 2;
  String get versionSourceStandardLabel => name;

  VersionCapabilities get versionCapabilities => VersionCapabilities(
    supportsReleaseTitle: supportsReleaseTitleVersionSource,
    supportsReleaseDate: showReleaseDateAsVersionToggle,
    matchingDisallowed: versionDetectionDisallowed,
    nativeCodeMatching: nativeVersionCodeMatching,
    regexAvailable: !excludeCommonSettingKeys.contains(
      'versionExtractionRegEx',
    ),
    standardSourceLabel: versionSourceStandardLabel,
  );

  String get sourceIdentifier => runtimeType.toString();

  RegExp? _hostMatchRegExp;

  /// Whether [host] matches this source's [hosts], honoring [allowSubDomains].
  /// The compiled pattern is cached because this runs for every app loaded and
  /// every URL resolved.
  bool matchesHost(String host) {
    return (_hostMatchRegExp ??= RegExp(
      '^${allowSubDomains ? '([^\\.]+\\.)*' : '(www\\.)?'}(${getSourceRegex(hosts)})\$',
    )).hasMatch(host);
  }

  Future<Map<String, String>?> getRequestHeaders(
    Map<String, dynamic> additionalSettings,
    String url, {
    bool forAPKDownload = false,
  }) async {
    return null;
  }

  /// Parses the per-app "Request headers" entries (`Name: Value` lines stored
  /// under `requestHeader` in `additionalSettings`) into a header map.
  /// Entries without a colon are ignored. Returns an empty map when no
  /// headers are configured.
  Map<String, String> parseRequestHeaders(
    Map<String, dynamic> additionalSettings,
  ) {
    final headers = <String, String>{};
    final entries = additionalSettings['requestHeader'];
    if (entries is! List) {
      return headers;
    }
    for (final entry in entries) {
      final line = entry is Map ? entry['requestHeader'] : null;
      if (line is! String || line.isEmpty) {
        continue;
      }
      final parts = line.split(':');
      if (parts.length < 2) {
        continue;
      }
      final name = parts[0].trim();
      if (name.isEmpty) {
        continue;
      }
      headers[name] = parts.sublist(1).join(':').trim();
    }
    return headers;
  }

  /// Form section that lets the user add per-app request headers. Sources
  /// that send these headers override [getRequestHeaders] using
  /// [parseRequestHeaders]. Pass [initialValue] to pre-fill an entry (e.g. a
  /// browser User-Agent); leave it empty to start with no headers.
  List<List<GeneratedFormItem>> requestHeaderFormItems({
    List<Map<String, dynamic>> initialValue = const [],
  }) => [
    [GeneratedFormHeader(label: tr('sectionRequestHeaders'))],
    [
      GeneratedFormSubForm(
        'requestHeader',
        [
          [
            GeneratedFormTextField(
              'requestHeader',
              label: tr('requestHeader'),
              required: false,
              additionalValidators: [
                (value) {
                  if ((value ?? 'empty:valid')
                          .split(':')
                          .map((e) => e.trim())
                          .where((e) => e.isNotEmpty)
                          .length <
                      2) {
                    return tr('invalidInput');
                  }
                  return null;
                },
              ],
            ),
          ],
        ],
        label: tr('requestHeader'),
        value: initialValue,
      ),
    ],
  ];

  Future<Map<String, List<String>>> getApkAbisByUrl(App app) async => const {};

  AppSource() {
    name = runtimeType.toString();
  }

  String standardizeUrl(String url) {
    url = preStandardizeUrl(url);
    if (!hostChanged) {
      url = sourceSpecificStandardizeURL(url);
    }
    return url;
  }

  App postProcessApp(App app) {
    return app;
  }

  Future<Map<String, dynamic>> buildMergedSettings(
    Map<String, dynamic> additionalSettings,
    SettingsProvider settingsProvider,
  ) async {
    return {
      ...additionalSettings,
      ...(await getSourceConfigValues(additionalSettings, settingsProvider)),
    };
  }

  Future<http.Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Object? postBody,
    Map<String, String>? headers,
  }) async {
    final sp = SettingsProvider();
    await sp.initializeSettings();
    final additionalSettingsPlusSourceConfig = await buildMergedSettings(
      additionalSettings,
      sp,
    );
    url = await generalReqPrefetchModifier(
      url,
      additionalSettingsPlusSourceConfig,
    );
    additionalSettingsPlusSourceConfig['url'] = url;
    additionalSettingsPlusSourceConfig['enableCertificatePinning'] =
        sp.enableCertificatePinning;
    additionalSettingsPlusSourceConfig['allowInsecureRedirects'] =
        allowInsecureRedirects;
    final method = postBody == null ? 'GET' : 'POST';
    final requestHeaders = <String, String>{
      ...?await getRequestHeaders(additionalSettingsPlusSourceConfig, url),
      ...?headers,
    };
    Future<http.Response> perform() async {
      return await HttpService().request(
        method,
        requestHeaders,
        additionalSettingsPlusSourceConfig,
        followRedirects: followRedirects,
        postBody: postBody,
        shareWithinUpdateBatch: shareUpdateRequests,
      );
    }

    if (!enableHostRequestGate) {
      return perform();
    }
    final uri = Uri.parse(url);
    final host = uri.host;
    final blockKey = '$host|${_hostGateBucket(uri)}';
    final gate = HostRequestGate.instance;
    final response = await gate.run(
      host,
      blockKey,
      maxConcurrentRequestsPerHost,
      perform,
    );
    gate.observe(blockKey, response.statusCode, response.headers);
    return response;
  }

  static String _hostGateBucket(Uri uri) {
    if (uri.path.contains('/wp-json/')) return 'api';
    if (uri.path.endsWith('/feed/')) return 'feed';
    return 'html';
  }

  Map<String, dynamic> runOnAddAppInputChange(String inputUrl) => {};

  /// Delegates to [ApkFilterService.apkContainerExtensions].
  static List<String> get apkContainerExtensions =>
      ApkFilterService.apkContainerExtensions;

  /// Delegates to [ApkFilterService.archiveExtensions].
  static List<String> get archiveExtensions =>
      ApkFilterService.archiveExtensions;

  /// Delegates to [ApkFilterService.tarballExtensions].
  static List<String> get tarballExtensions =>
      ApkFilterService.tarballExtensions;

  /// Delegates to [ApkFilterService.isApkOrContainerFile].
  static bool isApkOrContainerFile(
    String name, {
    bool includeArchives = false,
    bool includeTarballs = false,
  }) => ApkFilterService.isApkOrContainerFile(
    name,
    includeArchives: includeArchives,
    includeTarballs: includeTarballs,
  );

  /// A convenience for the common standardize-by-regex pattern: build a regex
  /// from the source's [hosts] plus the given subdomain prefix and path, match
  /// against [url], and return the match or throw [InvalidURLError].  Many
  /// sources (16+) repeat this block verbatim; subclasses can call this
  /// helper instead.
  String standardizeUrlWithRegex(
    String url, {
    required String subdomainPrefix,
    required String pathPattern,
  }) {
    final re = RegExp(
      '^https?://$subdomainPrefix${getSourceRegex(hosts)}$pathPattern',
      caseSensitive: false,
    );
    final match = re.firstMatch(url);
    if (match == null) throw InvalidURLError(name)..url = url;
    return match.group(0)!;
  }

  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    throw NotImplementedError();
  }

  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) {
    throw NotImplementedError();
  }

  /// Update-check entry point that also receives the app being updated, so
  /// sources can avoid repeat work (e.g. scraping) when nothing changed.
  /// Sources that do not need the previous app just inherit this delegate.
  Future<APKDetails> getLatestAPKDetailsWithContext(
    String standardUrl,
    Map<String, dynamic> additionalSettings, {
    App? currentApp,
  }) {
    return getLatestAPKDetails(standardUrl, additionalSettings);
  }

  /// Optional pre-pass before a batch of update checks, allowing sources to
  /// fetch shared data once (e.g. APKMirror's batched API lookup).
  Future<void> prefetchUpdateInfo(List<App> apps) async {}

  /// Per-source additional form items (e.g. GitHub's sort method, HTML's
  /// version regex).
  List<List<GeneratedFormItem>>
  get additionalSourceAppSpecificSettingFormItems => [];

  List<List<GeneratedFormItem>> get additionalSourceFormItemsAfterVersion => [];

  static List<GeneratedFormItem> get fallbackToOlderReleasesFormItem => [
    GeneratedFormSwitch(
      'fallbackToOlderReleases',
      label: tr('fallbackToOlderReleases'),
      value: true,
    ),
  ];

  static bool _isTruthy(dynamic value) => value == true || value == 'true';

  List<List<GeneratedFormItem>> _versionSettingFormItems(
    VersionCapabilities capabilities,
  ) {
    final rows = <List<GeneratedFormItem>>[];
    final available = capabilities.availableSources;
    final versionSourceDropdown = GeneratedFormDropdown(
      versionSourceSetting,
      [
        for (final source in available)
          MapEntry(source.name, versionSourceOptionLabel(capabilities, source)),
      ],
      label: tr('versionSourceLabel'),
      value: capabilities.defaultSource.name,
      required: false,
    );
    versionSourceDropdown.visibleWhen = (_) => available.length > 1;
    rows.add([GeneratedFormHeader(label: tr('sectionVersion'))]);
    rows.add([versionSourceDropdown]);

    final regexAvailable = capabilities.regexAvailable;
    if (capabilities.html && regexAvailable) {
      final versionRegex = GeneratedFormTextField(
        'versionExtractionRegEx',
        label: tr('versionExtractionRegEx'),
        required: false,
        additionalValidators: [(value) => regExValidator(value)],
      );
      versionRegex.visibleWhen = (values) =>
          resolveVersionSource(capabilities, values) == VersionSource.regex;
      versionRegex.requiredWhen = (values) =>
          resolveVersionSource(capabilities, values) == VersionSource.regex;
      final matchGroup = GeneratedFormTextField(
        'matchGroupToUse',
        label: tr('matchGroupToUse'),
        required: false,
        hint: '\$0',
      );
      matchGroup.visibleWhen = (values) =>
          resolveVersionSource(capabilities, values) == VersionSource.regex;
      final wholePage = GeneratedFormSwitch(
        'versionExtractWholePage',
        label: tr('versionExtractWholePage'),
        subtitle: 'versionExtractWholePageSubtitle',
      );
      wholePage.visibleWhen = (values) =>
          resolveVersionSource(capabilities, values) == VersionSource.regex;
      rows.add([versionRegex]);
      rows.add([matchGroup]);
      rows.add([wholePage]);
    } else if (!capabilities.isHtmlLike && regexAvailable) {
      bool isBaseMode(Map<String, dynamic> values) {
        final source = resolveVersionSource(capabilities, values);
        return source == VersionSource.source ||
            source == VersionSource.releaseTitle;
      }

      bool hasPerAppRegex(Map<String, dynamic> values) =>
          (values['versionExtractionRegEx']?.toString().trim() ?? '')
              .isNotEmpty;

      bool hasGlobalRegex() =>
          (SettingsProvider.activeGlobalVersionExtractionRegEx?.trim() ?? '')
              .isNotEmpty;

      final advancedToggle = GeneratedFormSwitch(
        versionExtractionAdvancedSetting,
        label: tr('versionExtractionAdvanced'),
        subtitle: 'versionExtractionAdvancedSubtitle',
        value: false,
      );
      advancedToggle.transient = true;
      advancedToggle.visibleWhen = (values) =>
          isBaseMode(values) && !hasPerAppRegex(values) && !hasGlobalRegex();
      final versionRegex = GeneratedFormTextField(
        'versionExtractionRegEx',
        label: tr('versionExtractionRegEx'),
        required: false,
        additionalValidators: [(value) => regExValidator(value)],
      );
      bool showOptionalRegex(Map<String, dynamic> values) =>
          isBaseMode(values) &&
          (hasPerAppRegex(values) ||
              hasGlobalRegex() ||
              _isTruthy(values[versionExtractionAdvancedSetting]));
      versionRegex.visibleWhen = showOptionalRegex;
      final matchGroup = GeneratedFormTextField(
        'matchGroupToUse',
        label: tr('matchGroupToUse'),
        required: false,
        hint: '\$0',
      );
      matchGroup.visibleWhen = showOptionalRegex;
      rows.add([advancedToggle]);
      rows.add([versionRegex]);
      rows.add([matchGroup]);
    }

    if (capabilities.hasApkFallback) {
      final pseudoMethod = GeneratedFormDropdown(
        'defaultPseudoVersioningMethod',
        [
          MapEntry('partialAPKHash', tr('partialAPKHash')),
          if (!capabilities.directApk)
            MapEntry('APKLinkHash', tr('APKLinkHash')),
          const MapEntry('ETag', 'ETag'),
        ],
        label: tr('pseudoVersioningMethod'),
        value: 'partialAPKHash',
        required: false,
      );
      pseudoMethod.visibleWhen = (values) {
        final source = resolveVersionSource(capabilities, values);
        return source == VersionSource.apk || source == VersionSource.pseudo;
      };
      pseudoMethod.labelBuilder = (values) =>
          resolveVersionSource(capabilities, values) == VersionSource.apk
          ? tr('apkFallbackLabel')
          : tr('pseudoVersioningMethod');
      pseudoMethod.subtitleBuilder = (values) =>
          resolveVersionSource(capabilities, values) == VersionSource.apk
          ? tr('apkFallbackSubtitle')
          : tr('pseudoVersionOnlySubtitle');
      rows.add([pseudoMethod]);
    }

    if (!capabilities.matchingDisallowed) {
      final compareSwitch = GeneratedFormSwitch(
        compareInstalledVersionSetting,
        label: tr('compareInstalledApp'),
        value: true,
        helpTextKey: 'reconcileWithInstalledAppHelp',
      );
      compareSwitch.transient = true;
      compareSwitch.visibleWhen = (values) =>
          resolveVersionPlan(capabilities, values).matchingAvailable;
      final compareUsing = GeneratedFormDropdown(
        installedVersionMatchChoiceSetting,
        [
          MapEntry(
            InstalledVersionMatch.name.name,
            tr('installedVersionMatchName'),
          ),
          MapEntry(
            InstalledVersionMatch.code.name,
            tr('installedVersionMatchCode'),
          ),
        ],
        label: tr('compareUsing'),
        value: InstalledVersionMatch.name.name,
        required: false,
      );
      compareUsing.transient = true;
      compareUsing.visibleWhen = (values) {
        final plan = resolveVersionPlan(capabilities, values);
        return plan.matchingAvailable &&
            _isTruthy(values[compareInstalledVersionSetting]) &&
            plan.canChooseVersionCode;
      };
      compareUsing.subtitleBuilder = (values) {
        if (values[installedVersionMatchChoiceSetting]?.toString() != 'code') {
          return null;
        }
        final source = resolveVersionSource(capabilities, values);
        if (capabilities.nativeCodeMatching) {
          return tr('compareUsingCodeNativeSubtitle');
        }
        if (capabilities.html && source == VersionSource.apk) {
          return tr('compareUsingCodeApkSubtitle');
        }
        return tr('compareUsingCodeRegexSubtitle');
      };
      rows.add([compareSwitch]);
      rows.add([compareUsing]);
    }
    return rows;
  }

  List<List<GeneratedFormItem>> get _apkAppSettingFormItems => [
    [
      GeneratedFormTextField(
        'apkFilterRegEx',
        label: tr('filterAPKsByRegEx'),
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
        'invertAPKFilter',
        label: '${tr('invertRegEx')} (${tr('filterAPKsByRegEx')})',
        value: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'autoApkFilterByArch',
        label: tr('autoApkFilterByArch'),
        value: true,
      ),
    ],
  ];

  List<List<GeneratedFormItem>> get _updateAppSettingFormItems => [
    [
      GeneratedFormSlider(
        'minimumUpdateAgeDays',
        [
          const MapEntry('', 'useGlobalDefault'),
          for (final days in minimumUpdateAgeOptions)
            MapEntry(days.toString(), days == 0 ? 'none' : days.toString()),
        ],
        label: tr('minimumUpdateAgeDays'),
        value: '',
        required: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'exemptFromBackgroundUpdates',
        label: tr('exemptFromBackgroundUpdates'),
      ),
    ],
    [
      GeneratedFormSwitch(
        'skipUpdateNotifications',
        label: tr('skipUpdateNotifications'),
      ),
    ],
    [
      GeneratedFormSwitch(
        'refreshBeforeDownload',
        label: tr('refreshBeforeDownload'),
      ),
    ],
    [
      GeneratedFormSwitch(
        'detectionDateAsReleaseDate',
        label: tr('detectionDateAsReleaseDate'),
      ),
    ],
  ];

  List<List<GeneratedFormItem>> get _appAppSettingFormItems => [
    [GeneratedFormSwitch('trackOnly', label: tr('trackOnly'))],
    [GeneratedFormTextField('appName', label: tr('appName'), required: false)],
    [GeneratedFormTextField('appAuthor', label: tr('author'), required: false)],
    [
      GeneratedFormDropdown(
        'installerMode',
        [
          const MapEntry('', 'useGlobalDefault'),
          MapEntry(InstallerMode.system.name, 'installMethodSystem'),
          MapEntry(InstallerMode.shizuku.name, 'installMethodShizuku'),
          MapEntry(InstallerMode.external.name, 'installMethodExternal'),
          MapEntry(InstallerMode.root.name, 'installMethodRoot'),
        ],
        label: tr('installMethod'),
        required: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'shizukuPretendToBeGooglePlay',
        label: tr('shizukuPretendToBeGooglePlay'),
        value: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'allowInsecure',
        label: tr('allowInsecure'),
        value: false,
      ),
    ],
    [
      GeneratedFormTextField(
        'allowedSigningCertHashes',
        label: tr('allowedSigningCertHashes'),
        hint: 'AA:BB:CC:…',
        required: false,
        max: 4,
        helpUrl: 'https://developer.android.com/tools/apksigner',
        additionalValidators: [
          (value) =>
              isValidCertHashList(value) ? null : tr('invalidSigningCertHash'),
        ],
      ),
    ],
    [GeneratedFormTextField('about', label: tr('about'), required: false)],
  ];

  List<List<GeneratedFormItem>> _filterExcludedKeys(
    List<List<GeneratedFormItem>> items,
  ) => items
      .map(
        (e) => e
            .where((ee) => !excludeCommonSettingKeys.contains(ee.key))
            .toList(),
      )
      .where((e) => e.isNotEmpty)
      .toList();

  /// Combines per-source form items with the common app-setting form items,
  /// grouped into labelled sections and with conditional items (zip/tarball
  /// options, version settings) included. Cloned so that callers cannot mutate
  /// the shared source-owned form items. Rebuilt on every access so that labels
  /// pick up the current locale via tr().
  List<List<GeneratedFormItem>> get combinedAppSpecificSettingFormItems {
    final capabilities = versionCapabilities;
    final versionItems = _filterExcludedKeys(
      cloneFormItems(_versionSettingFormItems(capabilities)),
    );

    final apkItems = _filterExcludedKeys(
      cloneFormItems(_apkAppSettingFormItems),
    );
    if (allowIncludeZips) {
      apkItems.addAll([
        [
          GeneratedFormSwitch(
            'includeZips',
            label: tr('includeZips'),
            value: false,
          ),
        ],
        [
          GeneratedFormTextField(
            'zippedApkFilterRegEx',
            label: tr('zippedApkFilterRegEx'),
            required: false,
            additionalValidators: [
              (value) {
                return regExValidator(value);
              },
            ],
          ),
        ],
      ]);
    }
    if (allowIncludeTarballs) {
      apkItems.addAll([
        [
          GeneratedFormSwitch(
            'includeTarballs',
            label: tr('includeTarballs'),
            value: false,
          ),
        ],
        [
          GeneratedFormTextField(
            'tarballedApkFilterRegEx',
            label: tr('tarballedApkFilterRegEx'),
            required: false,
            additionalValidators: [
              (value) {
                return regExValidator(value);
              },
            ],
          ),
        ],
      ]);
    }

    final updateItems = _filterExcludedKeys(
      cloneFormItems(_updateAppSettingFormItems),
    );
    final appItems = _filterExcludedKeys(
      cloneFormItems(_appAppSettingFormItems),
    );

    return [
      // Clone so callers (e.g. the add-app form pre-filling default values)
      // can't mutate the source-owned items. Sources are now cached/shared, so
      // an in-place edit here would otherwise leak across apps.
      ...cloneFormItems(additionalSourceAppSpecificSettingFormItems),
      ...versionItems,
      ...cloneFormItems(additionalSourceFormItemsAfterVersion),
      if (apkItems.isNotEmpty) ...[
        [GeneratedFormHeader(label: tr('sectionApkSelection'))],
        ...apkItems,
      ],
      if (updateItems.isNotEmpty) ...[
        [GeneratedFormHeader(label: tr('sectionUpdateOptions'))],
        ...updateItems,
      ],
      if (appItems.isNotEmpty) ...[
        [GeneratedFormHeader(label: tr('sectionAppOptions'))],
        ...appItems,
      ],
      [
        GeneratedFormHeader(
          id: updateHealthSectionId,
          label: tr('sectionUpdateHealthDetection'),
        ),
      ],
      ...updateHealthOverrideFormItems(),
    ];
  }

  bool get hasAppSpecificSettings =>
      combinedAppSpecificSettingFormItems.isNotEmpty;

  /// Flattened, read-only view of [combinedAppSpecificSettingFormItems],
  /// used by callers that only need to enumerate keys without cloning.
  List<GeneratedFormItem> get flatCombinedFormItemsReadOnly =>
      combinedAppSpecificSettingFormItems.expand((row) => row).toList();

  /// Source-level additional settings (not specific to Apps) backed by [SettingsProvider].
  /// If the source has been overridden, per-app additional settings take precedence.
  List<GeneratedFormItem> get sourceConfigSettingFormItems => [];
  Future<Map<String, String>> getSourceConfigValues(
    Map<String, dynamic> additionalSettings,
    SettingsProvider settingsProvider,
  ) async {
    final Map<String, String> results = {};
    for (var e in sourceConfigSettingFormItems) {
      var val = hostChanged && !hostIdenticalDespiteAnyChange
          ? (additionalSettings[e.key] ??
                (e is GeneratedFormSwitch ? false : ''))
          : (additionalSettings[e.key] is String &&
                (additionalSettings[e.key] as String).isNotEmpty)
          ? additionalSettings[e.key]
          : (e is GeneratedFormSwitch
                ? settingsProvider.getSettingBool(e.key).toString()
                : settingsProvider.getSettingString(e.key));
      if (val != null) {
        if (e is GeneratedFormSwitch) {
          val = val.toString();
        }
        results[e.key] = val;
      }
    }
    return results;
  }

  String? changeLogPageFromStandardUrl(String standardUrl) {
    return changeLogPageIsStandardUrl ? standardUrl : null;
  }

  Future<String?> getSourceNote() async {
    return null;
  }

  Future<String> assetUrlPrefetchModifier(
    String assetUrl,
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    return assetUrl;
  }

  Future<String> generalReqPrefetchModifier(
    String reqUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    return reqUrl;
  }

  bool canSearch = false;
  List<SourceSearchProfile> get searchProfiles => [
    SourceSearchProfile(id: name, name: name),
  ];
  bool includeAdditionalOptsInMainSearch = false;
  List<GeneratedFormItem> get searchQuerySettingFormItems => [];

  /// Search query settings for a specific instance URL. Sources can use [url]
  /// to adjust defaults (e.g. only prefill credentials for their default host).
  /// [settingsProvider] is the caller's initialized provider when available.
  List<GeneratedFormItem> searchQuerySettingItemsForUrl(
    String url, {
    SettingsProvider? settingsProvider,
  }) => searchQuerySettingFormItems;

  Future<Map<String, List<String>>> search(
    String query, {
    Map<String, dynamic> querySettings = const {},
  }) {
    throw NotImplementedError();
  }

  static String stripLastPathSegment(String url) {
    final uri = Uri.parse(url);
    return uri
        .replace(
          pathSegments: uri.pathSegments.sublist(
            0,
            uri.pathSegments.length - 1,
          ),
        )
        .toString();
  }

  static Future<String?> tryInferAppIdFromLastPathSegment(
    String standardUrl,
  ) async {
    return Uri.parse(
      standardUrl,
    ).pathSegments.where((s) => s.isNotEmpty).lastOrNull;
  }

  Future<String?> tryInferringAppId(
    String standardUrl, {
    Map<String, dynamic> additionalSettings = const {},
  }) async {
    if (inferAppIdFromUrlPath) {
      return tryInferAppIdFromLastPathSegment(standardUrl);
    }
    return null;
  }
}

// ========================================================================
// MassAppUrlSource — abstract base for mass URL import sources.
// ========================================================================

abstract class MassAppUrlSource {
  String get name;
  List<String> get requiredArgs;
  Future<Map<String, List<String>>> getUrlsWithDescriptions(List<String> args);
}
