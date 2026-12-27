import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/source_provider.dart';

class SideQuest extends AppSource {
  SideQuest() {
    hosts = ['sidequestvr.com', 'sdq.st'];
    trustedApkHosts = ['cdn.sidequestvr.com'];
    name = 'SideQuest';
    naiveStandardVersionDetection = true;
    showReleaseDateAsVersionToggle = true;
    nativeVersionCodeMatching = true;
    changeLogPageIsStandardUrl = true;
    canSearch = true;
  }

  static const String _apiBaseUrl = 'https://api.sidequestvr.com/v2';

  static final RegExp _urlRegExp = RegExp(
    r'^https?://(?:www\.)?(?:sidequestvr\.com/(?:#/)?app/|sdq\.st/a/)(\d+)(?:/[^?#]*)?(?:[?#].*)?$',
    caseSensitive: false,
  );

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    final match = _urlRegExp.firstMatch(url);
    final appId = match?.group(1);
    if (appId == null) {
      throw InvalidURLError(name)..url = url;
    }
    return 'https://sidequestvr.com/app/$appId';
  }

  String? _extractListingId(String standardUrl) {
    return _urlRegExp.firstMatch(standardUrl)?.group(1);
  }

  Future<Map<String, dynamic>> _fetchAppDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    final listingId = _extractListingId(standardUrl);
    if (listingId == null) {
      throw InvalidURLError(name)..url = standardUrl;
    }
    final res = await sourceRequest(
      '$_apiBaseUrl/apps/$listingId',
      additionalSettings,
    );
    ensureHttpSuccess(res);
    final decoded = jsonDecode(res.body);
    if (decoded is Map<String, dynamic> && decoded['apps_id'] != null) {
      return decoded;
    }
    throw NoReleasesError();
  }

  /// Returns the app's Android package name, ignoring SideQuest's synthetic
  /// `com.autogen.*` placeholders used for listings without an uploaded APK.
  String? _extractPackageName(Map<String, dynamic> appDetails) {
    final raw = appDetails['packagename']?.toString().trim();
    if (raw == null || raw.isEmpty || raw.startsWith('com.autogen.')) {
      return null;
    }
    return raw;
  }

  /// Parses a SideQuest Unix timestamp in milliseconds (returned as either an
  /// `int` or a numeric `String`) into a UTC [DateTime].
  DateTime? _parseTimestampMs(dynamic raw) {
    if (raw == null) return null;
    final ms = raw is int ? raw : int.tryParse(raw.toString().trim());
    if (ms == null || ms <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
  }

  bool _isHttpUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  /// Extracts HTTP(S) URLs from a SideQuest `urls[].link_url` field.
  ///
  /// SideQuest stores `link_url` as either a plain URL string, a JSON object
  /// mapping numeric platform IDs to URLs (e.g. `{"1": "..."}` for Quest,
  /// `{"6": "..."}` for Pico), or a JSON array of URLs. Quest (`"1"`) and
  /// non-platform-specific URLs receive priority `0`; other platforms get `1`.
  List<({String url, int priority})> _extractUrlsFromLinkField(
    dynamic rawLinkUrl,
  ) {
    if (rawLinkUrl is! String) return const [];
    final trimmed = rawLinkUrl.trim();
    if (trimmed.isEmpty) return const [];
    if (trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final result = <({String url, int priority})>[];
          for (final entry in decoded.entries) {
            final url = entry.value?.toString().trim() ?? '';
            if (!_isHttpUrl(url)) continue;
            final key = entry.key.toString();
            result.add((url: url, priority: key == '1' ? 0 : 1));
          }
          return result;
        }
      } catch (_) {
        return const [];
      }
    }
    if (trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is List) {
          return decoded
              .map((e) => e?.toString().trim() ?? '')
              .where(_isHttpUrl)
              .map((url) => (url: url, priority: 0))
              .toList();
        }
      } catch (_) {
        return const [];
      }
    }
    if (_isHttpUrl(trimmed)) {
      return [(url: trimmed, priority: 0)];
    }
    return const [];
  }

  /// Collects deduplicated installable APK/container URLs from the listing's
  /// `urls` array, filtering out social, website, and store links and sorting
  /// Quest/generic entries ahead of other platform-specific builds.
  List<String> _extractApkUrls(Map<String, dynamic> appDetails) {
    final rawUrls = appDetails['urls'];
    if (rawUrls is! List) return const [];
    final seen = <String>{};
    final prioritized = <({String url, int priority})>[];
    for (final entry in rawUrls) {
      if (entry is! Map) continue;
      final provider = entry['provider']?.toString().trim().toLowerCase() ?? '';
      final extn = entry['extn']?.toString().trim().toLowerCase() ?? '';
      final candidates = _extractUrlsFromLinkField(entry['link_url']);
      for (final candidate in candidates) {
        final path = Uri.tryParse(candidate.url)?.path ?? '';
        final isContainerPath = AppSource.isApkOrContainerFile(
          path,
          includeArchives: allowIncludeZips,
          includeTarballs: allowIncludeTarballs,
        );
        final isApkProvider =
            (provider == 'apk' || provider == 'github release') &&
            (extn == 'apk' ||
                extn == 'xapk' ||
                extn == 'apkm' ||
                extn == 'apks');
        if ((isContainerPath || isApkProvider) && seen.add(candidate.url)) {
          prioritized.add(candidate);
        }
      }
    }
    prioritized.sort((a, b) => a.priority.compareTo(b.priority));
    return prioritized.map((e) => e.url).toList();
  }

  @override
  Future<String?> tryInferringAppId(
    String standardUrl, {
    Map<String, dynamic> additionalSettings = const {},
  }) async {
    final details = await _fetchAppDetails(standardUrl, additionalSettings);
    return _extractPackageName(details);
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    try {
      final appDetails = await _fetchAppDetails(
        standardUrl,
        additionalSettings,
      );
      final appName = appDetails['name']?.toString().trim();
      final author = appDetails['user_name']?.toString().trim();
      final versionName = appDetails['versionname']?.toString().trim();
      final versionCode = appDetails['versioncode']?.toString().trim();
      final useVersionCode = usesVersionCodeAsInstalledVersion(
        TypedSettings(additionalSettings),
      );
      final String? version = useVersionCode
          ? (versionCode != null && versionCode.isNotEmpty
                ? versionCode
                : versionName)
          : (versionName != null && versionName.isNotEmpty
                ? versionName
                : versionCode);
      if (version == null || version.isEmpty) {
        throw NoVersionError();
      }

      final apkUrls = _extractApkUrls(appDetails);
      if (apkUrls.isEmpty) {
        throw NoAPKError();
      }

      final releaseDate =
          _parseTimestampMs(appDetails['updated']) ??
          _parseTimestampMs(appDetails['created']);

      return APKDetails(
        version,
        getApkUrlsFromUrls(apkUrls),
        AppNames(
          author != null && author.isNotEmpty ? author : name,
          appName != null && appName.isNotEmpty ? appName : tr('app'),
        ),
        releaseDate: releaseDate,
        appId: _extractPackageName(appDetails),
      );
    } catch (e) {
      rethrowOrWrapError(e);
    }
  }

  @override
  Future<Map<String, List<String>>> search(
    String query, {
    Map<String, dynamic> querySettings = const {},
  }) async {
    final res = await sourceRequest(
      '$_apiBaseUrl/apps?search=${Uri.encodeQueryComponent(query)}&app_download_method=3&limit=25',
      {},
    );
    ensureHttpSuccess(res);
    final decoded = jsonDecode(res.body);
    if (decoded is! List) {
      return {};
    }
    final results = <String, List<String>>{};
    for (final item in decoded) {
      if (item is! Map) continue;
      final id = item['apps_id'];
      final appName = item['name']?.toString().trim();
      if (id == null || appName == null || appName.isEmpty) continue;
      final summary = item['summary']?.toString().trim() ?? '';
      results['https://sidequestvr.com/app/$id'] = [appName, summary];
    }
    return results;
  }
}
