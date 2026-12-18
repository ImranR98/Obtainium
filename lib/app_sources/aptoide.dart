import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/source_provider.dart';

class Aptoide extends AppSource {
  Aptoide() {
    name = 'Aptoide';
    hosts = ['aptoide.com'];
    allowSubDomains = true;
    naiveStandardVersionDetection = true;
    showReleaseDateAsVersionToggle = true;
  }

  static const String _apiBaseUrl = 'https://ws2.aptoide.com/api/7';

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    return standardizeUrlWithRegex(
      url,
      subdomainPrefix: r'([^\.]+\.)+',
      pathPattern: '',
    );
  }

  String? _unameFromUrl(String standardUrl) {
    final host = Uri.tryParse(standardUrl)?.host;
    if (host == null || host.isEmpty) return null;
    final labels = host.toLowerCase().split('.');
    if (labels.length < 4 || labels[0] == 'www' || labels[0].isEmpty) {
      return null;
    }
    return labels[0];
  }

  Future<Map<String, dynamic>> getAppDetailsJSON(
    String standardUrl,
    Map<String, dynamic> additionalSettings, {
    String? packageName,
  }) async {
    final uname = _unameFromUrl(standardUrl);
    final package = packageName?.trim();
    final query = uname != null
        ? 'package_uname=${Uri.encodeQueryComponent(uname)}'
        : package != null && package.isNotEmpty
        ? 'package_name=${Uri.encodeQueryComponent(package)}'
        : null;
    if (query == null) {
      throw NoReleasesError();
    }
    final res = await sourceRequest(
      '$_apiBaseUrl/getApp?$query',
      additionalSettings,
    );
    ensureHttpSuccess(res);
    final data = jsonDecode(res.body)?['nodes']?['meta']?['data'];
    if (data is Map<String, dynamic>) {
      return data;
    }
    throw NoReleasesError();
  }

  @override
  Future<String?> tryInferringAppId(
    String standardUrl, {
    Map<String, dynamic> additionalSettings = const {},
  }) async {
    final details = await getAppDetailsJSON(standardUrl, additionalSettings);
    return details['package']?.toString();
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) {
    return getLatestAPKDetailsWithContext(
      standardUrl,
      additionalSettings,
      currentApp: null,
    );
  }

  @override
  Future<APKDetails> getLatestAPKDetailsWithContext(
    String standardUrl,
    Map<String, dynamic> additionalSettings, {
    App? currentApp,
  }) async {
    try {
      final packageName = currentApp != null && !isTempId(currentApp)
          ? currentApp.id
          : null;
      final appDetails = await getAppDetailsJSON(
        standardUrl,
        additionalSettings,
        packageName: packageName,
      );
      final String appName = appDetails['name'] ?? tr('app');
      final String author = appDetails['developer']?['name'] ?? name;
      final String? dateStr = appDetails['updated'];
      final String? version = appDetails['file']?['vername'];
      final String? apkUrl = appDetails['file']?['path'];
      if (version == null || version.isEmpty) {
        throw NoVersionError();
      }
      if (apkUrl == null) {
        throw NoAPKError();
      }
      DateTime? relDate;
      if (dateStr != null) {
        relDate = DateTime.tryParse(dateStr);
      }

      return APKDetails(
        version,
        getApkUrlsFromUrls([apkUrl]),
        AppNames(author, appName),
        releaseDate: relDate,
        appId: appDetails['package']?.toString(),
      );
    } catch (e) {
      rethrowOrWrapError(e);
    }
  }
}
