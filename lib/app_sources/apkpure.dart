import 'dart:async';
import 'dart:convert';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/utils/min_update_age.dart';

class APKPure extends AppSource {
  APKPure() {
    name = 'APKPure';
    hosts = ['apkpure.net', 'apkpure.com'];
    allowSubDomains = true;
    naiveStandardVersionDetection = true;
    showReleaseDateAsVersionToggle = true;
    inferAppIdFromUrlPath = true;
  }

  static const String _apiBaseUrl =
      'https://tapi.pureapk.com/v3/get_app_his_version?package_name';

  @override
  List<List<GeneratedFormItem>>
  get additionalSourceAppSpecificSettingFormItems => [
    [GeneratedFormHeader(label: tr('sectionReleaseSelection'))],
    AppSource.fallbackToOlderReleasesFormItem,
    [
      GeneratedFormSwitch(
        'stayOneVersionBehind',
        label: tr('stayOneVersionBehind'),
        value: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'useFirstApkOfVersion',
        label: tr('useFirstApkOfVersion'),
        value: true,
      ),
    ],
  ];

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    final RegExp standardUrlRegExB = RegExp(
      '^https?://m.${getSourceRegex(hosts)}(/+[^/]{2})?/+[^/]+/+[^/]+',
      caseSensitive: false,
    );
    RegExpMatch? match = standardUrlRegExB.firstMatch(url);
    if (match != null) {
      final uri = Uri.parse(url);
      url = 'https://${uri.host.substring(2)}${uri.path}';
    }
    final RegExp standardUrlRegExA = RegExp(
      '^https?://(www\\.)?${getSourceRegex(hosts)}(/+[^/]{2})?/+[^/]+/+[^/]+',
      caseSensitive: false,
    );
    match = standardUrlRegExA.firstMatch(url);
    if (match == null) {
      throw InvalidURLError(name);
    }
    return match.group(0)!;
  }

  Future<APKDetails> getDetailsForVersion(
    List<Map<String, dynamic>> versionVariants,
    List<String> supportedArchs,
    Map<String, dynamic> additionalSettings,
  ) async {
    var apkUrls = versionVariants
        .map((e) {
          final String? appId = e['package_name']?.toString();
          final String? versionCode = e['version_code']?.toString();
          if (appId == null || versionCode == null) {
            return null;
          }

          final rawArch = e['native_code'];
          List<String> architectures = rawArch is List
              ? rawArch.map((a) => a.toString()).toList()
              : <String>[];
          final String architectureString = architectures.join(',');
          if (architectures.contains('universal') ||
              architectures.contains('unlimited')) {
            architectures = [];
          }
          if (additionalSettings['autoApkFilterByArch'] == true &&
              architectures.isNotEmpty &&
              architectures.where((a) => supportedArchs.contains(a)).isEmpty) {
            return null;
          }

          final asset = e['asset'];
          final String? type = asset is Map ? asset['type']?.toString() : null;
          final String? downloadUri = asset is Map
              ? asset['url']?.toString()
              : null;
          if (type == null || downloadUri == null) {
            return null;
          }

          final archSuffix = architectureString.isNotEmpty
              ? '-$architectureString'
              : '';
          return MapEntry(
            '$appId-$versionCode$archSuffix.${type.toLowerCase()}',
            downloadUri,
          );
        })
        .nonNulls
        .toList();
    final seenApkKeys = <String>{};
    apkUrls = apkUrls.where((e) => seenApkKeys.add(e.key)).toList();

    if (apkUrls.isEmpty) {
      throw NoAPKError();
    }

    final v = versionVariants.first;
    final String? version = v['version_name']?.toString();
    if (version == null || version.isEmpty) {
      throw NoVersionError();
    }
    final String author = v['developer']?.toString() ?? name;
    final String appName = v['title']?.toString() ?? tr('app');
    final DateTime? releaseDate = v['update_date'] != null
        ? DateTime.tryParse(v['update_date'].toString())
        : null;
    String? changeLog = v['whatsnew'];
    if (changeLog != null && changeLog.isEmpty) {
      changeLog = null;
    }

    if (additionalSettings['autoApkFilterByArch'] == true) {
      apkUrls = ApkFilterService().sortApksByArch(apkUrls, supportedArchs);
    }
    if (additionalSettings['useFirstApkOfVersion'] == true) {
      apkUrls = [apkUrls.first];
    }

    return APKDetails(
      version,
      apkUrls,
      AppNames(author, appName),
      releaseDate: releaseDate,
      changeLog: changeLog,
    );
  }

  @override
  Future<Map<String, String>?> getRequestHeaders(
    Map<String, dynamic> additionalSettings,
    String url, {
    bool forAPKDownload = false,
  }) async {
    if (forAPKDownload) {
      return null;
    } else {
      try {
        final androidInfo = await DeviceInfoPlugin().androidInfo;
        return {
          'Ual-Access-Businessid': 'projecta',
          'Ual-Access-ProjectA':
              '{"device_info":{"os_ver":"${androidInfo.version.sdkInt}"}}',
        };
      } catch (e) {
        AppLogger.error(e, message: 'Failed to get device info headers');
        return null;
      }
    }
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    try {
      final String? appId = await tryInferringAppId(standardUrl);
      if (appId == null) {
        throw NoReleasesError();
      }

      List<String> supportedArchs;
      try {
        supportedArchs = (await DeviceInfoPlugin().androidInfo).supportedAbis;
      } catch (e) {
        AppLogger.error(e, message: 'Failed to get supported ABIs');
        supportedArchs = [];
      }

      final res = await sourceRequest(
        '$_apiBaseUrl=$appId&hl=en',
        additionalSettings,
      );
      ensureHttpSuccess(res);
      List<Map<String, dynamic>> apks;
      try {
        apks = (jsonDecode(res.body)['version_list'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
      } catch (e) {
        AppLogger.error(e, message: 'Failed to parse version list');
        throw NoReleasesError();
      }

      // group by version
      final List<List<Map<String, dynamic>>> versions = apks
          .fold<Map<String, List<Map<String, dynamic>>>>({}, (
            Map<String, List<Map<String, dynamic>>> val,
            Map<String, dynamic> element,
          ) {
            final v = element['version_name'] as String? ?? '';
            if (!val.containsKey(v)) {
              val[v] = [];
            }
            val[v]?.add(element);
            return val;
          })
          .values
          .toList();

      if (versions.isEmpty) {
        throw NoReleasesError();
      }

      final int minAgeDays = await effectiveMinUpdateAgeDays(
        additionalSettings,
      );
      DateTime? versionUpdateDate(List<Map<String, dynamic>> variants) {
        final raw = variants.first['update_date'];
        return raw != null ? DateTime.tryParse(raw.toString()) : null;
      }

      List<Map<String, dynamic>>? tooYoungVersion;
      for (var i = 0; i < versions.length; i++) {
        final v = versions[i];
        try {
          if (i == 0 && additionalSettings['stayOneVersionBehind'] == true) {
            if (additionalSettings['fallbackToOlderReleases'] != true &&
                versions.length < 2) {
              throw NoReleasesError();
            }
            continue;
          }
          if (isReleaseTooYoung(versionUpdateDate(v), minAgeDays)) {
            tooYoungVersion ??= v;
            continue;
          }
          return await getDetailsForVersion(
            v,
            supportedArchs,
            additionalSettings,
          );
        } catch (e) {
          if (additionalSettings['fallbackToOlderReleases'] != true ||
              i == versions.length - 1) {
            rethrow;
          }
        }
      }
      // No version old enough: use the newest so the provider can suppress it.
      if (tooYoungVersion != null) {
        return await getDetailsForVersion(
          tooYoungVersion,
          supportedArchs,
          additionalSettings,
        );
      }
      throw NoAPKError();
    } catch (e) {
      rethrowOrWrapError(e);
    }
  }
}
