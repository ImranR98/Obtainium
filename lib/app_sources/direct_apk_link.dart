import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/app_sources/html.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/source_provider.dart';

/// Tracks an APK at a direct URL (e.g. `https://example.com/app.apk`).
/// Delegates version detection and downloading to [HTML] with pseudo-versioning
/// (partial APK hash or ETag).
class DirectAPKLink extends AppSource {
  final HTML html = HTML();

  @override
  String get name => tr('directAPKLink');

  DirectAPKLink() {
    versionDetectionDisallowed = true;
    excludeCommonSettingKeys = [
      'versionExtractionRegEx',
      'matchGroupToUse',
      'apkFilterRegEx',
      'autoApkFilterByArch',
    ];
  }

  @override
  List<List<GeneratedFormItem>>
  get additionalSourceAppSpecificSettingFormItems => [
    [GeneratedFormHeader(label: tr('sectionRequestHeaders'))],
    ...html.additionalSourceAppSpecificSettingFormItems.where(
      (element) =>
          element.where((element) => element.key == 'requestHeader').isNotEmpty,
    ),
    [GeneratedFormHeader(label: tr('sectionZipOptions'))],
    [
      GeneratedFormTextField(
        'zippedApkFilterRegEx',
        label: tr('zippedApkFilterRegEx'),
        required: false,
        additionalValidators: [(value) => regExValidator(value)],
      ),
    ],
  ];

  @override
  List<List<GeneratedFormItem>> get additionalVersionFallbackFormItems => [
    [
      GeneratedFormSwitch(
        extractVersionFromApkSetting,
        label: tr('extractVersionFromApk'),
        subtitle: 'extractVersionFromApkSubtitle',
        value: true,
      ),
    ],
    [
      GeneratedFormDropdown(
        'defaultPseudoVersioningMethod',
        [
          MapEntry('partialAPKHash', tr('partialAPKHash')),
          const MapEntry('ETag', 'ETag'),
        ],
        label: tr('defaultPseudoVersioningMethod'),
        subtitle: 'defaultPseudoVersioningMethodSubtitle',
        value: 'partialAPKHash',
        required: false,
      ),
    ],
  ];

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    if (!forSelection) {
      return Uri.tryParse(url)?.toString() ?? url;
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !AppSource.isApkOrContainerFile(
          uri.path,
          includeArchives: true,
          includeTarballs: true,
        )) {
      throw InvalidURLError(name);
    }
    return url;
  }

  @override
  Future<Map<String, String>?> getRequestHeaders(
    Map<String, dynamic> additionalSettings,
    String url, {
    bool forAPKDownload = false,
  }) {
    return html.getRequestHeaders(
      additionalSettings,
      url,
      forAPKDownload: forAPKDownload,
    );
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    try {
      final additionalSettingsNew = getDefaultValuesFromFormItems(
        html.combinedAppSpecificSettingFormItems,
      );
      for (final key in const [
        extractVersionFromApkSetting,
        latestVersionIsPseudoSetting,
        autoDisabledSettingNoticesSetting,
      ]) {
        if (additionalSettings.containsKey(key)) {
          additionalSettingsNew[key] = additionalSettings[key];
        }
      }
      for (var s in additionalSettings.keys) {
        if (additionalSettingsNew.containsKey(s)) {
          additionalSettingsNew[s] = additionalSettings[s];
        }
      }
      additionalSettingsNew['directAPKLink'] = true;
      setInstalledVersionMatch(
        additionalSettingsNew,
        InstalledVersionMatch.off,
      );
      final details = await html.getLatestAPKDetails(
        standardUrl,
        additionalSettingsNew,
      );
      for (final key in const [
        extractVersionFromApkSetting,
        latestVersionIsPseudoSetting,
        autoDisabledSettingNoticesSetting,
      ]) {
        if (additionalSettingsNew.containsKey(key)) {
          additionalSettings[key] = additionalSettingsNew[key];
        } else {
          additionalSettings.remove(key);
        }
      }
      setInstalledVersionMatch(additionalSettings, InstalledVersionMatch.off);
      return details;
    } catch (e) {
      rethrowOrWrapError(e);
    }
  }
}
