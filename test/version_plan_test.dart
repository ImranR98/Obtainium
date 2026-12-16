import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/codeberg.dart';
import 'package:obtainium/app_sources/direct_apk_link.dart';
import 'package:obtainium/app_sources/farsroid.dart';
import 'package:obtainium/app_sources/fdroid.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/app_sources/html.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/app_json_migration.dart';

Map<String, dynamic> storedApp(
  String url,
  Map<String, dynamic> settings, {
  String? overrideSource,
}) => {
  'id': 'com.example.app',
  'url': url,
  'author': 'example',
  'name': 'App',
  'installedVersion': '1.0',
  'latestVersion': '1.0',
  'apkUrls': jsonEncode([
    ['app.apk', 'https://example.com/app.apk'],
  ]),
  'otherAssetUrls': '[]',
  'preferredApkIndex': 0,
  'additionalSettings': jsonEncode(settings),
  'overrideSource': overrideSource,
  'pinned': false,
  'disabled': false,
  'categories': <String>[],
};

Map<String, dynamic> migrate(
  String url,
  Map<String, dynamic> settings, {
  String? overrideSource,
}) {
  final migrated = appJSONCompatibilityModifiers(
    storedApp(url, settings, overrideSource: overrideSource),
  );
  return jsonDecode(migrated['additionalSettings']) as Map<String, dynamic>;
}

void main() {
  group('version source resolution and migration', () {
    test('keeps new-format versionSource values', () {
      final settings = migrate('https://github.com/example/app', {
        versionSourceSetting: 'releaseTitle',
        'releaseDateAsVersion': true,
        'releaseTitleAsVersion': false,
      });
      expect(settings[versionSourceSetting], 'releaseTitle');
      expect(settings['releaseDateAsVersion'], false);
      expect(settings['releaseTitleAsVersion'], true);
    });

    test('migrates legacy GitHub options', () {
      final title = migrate('https://github.com/example/app', {
        'releaseTitleAsVersion': true,
        'versionDetection': true,
      });
      expect(title[versionSourceSetting], 'releaseTitle');
      expect(title['releaseTitleAsVersion'], true);

      final date = migrate('https://github.com/example/app', {
        'releaseDateAsVersion': true,
        'versionDetection': false,
      });
      expect(date[versionSourceSetting], 'releaseDate');
      expect(date['releaseDateAsVersion'], true);
      expect(date[installedVersionMatchSetting], 'off');

      final source = migrate('https://github.com/example/app', {
        'versionDetection': true,
        'useVersionCodeAsOSVersion': true,
      });
      expect(source[versionSourceSetting], 'source');
      expect(source[installedVersionMatchSetting], 'code');
    });

    test('migrates HTML legacy modes in the same effective order', () {
      final regex = migrate('https://example.com/apps', {
        'versionExtractionRegEx': r'v(.+)',
        'matchGroupToUse': '1',
        'extractVersionFromApk': true,
        'versionDetection': true,
      }, overrideSource: 'HTML');
      expect(regex[versionSourceSetting], 'regex');
      expect(regex[extractVersionFromApkSetting], true);

      final pseudo = migrate('https://example.com/apps', {
        'versionExtractionRegEx': '',
        'extractVersionFromApk': false,
        'versionDetection': false,
      }, overrideSource: 'HTML');
      expect(pseudo[versionSourceSetting], 'pseudo');
      expect(pseudo[extractVersionFromApkSetting], false);
      expect(pseudo[installedVersionMatchSetting], 'off');

      final autoDisabled = migrate('https://example.com/apps', {
        'versionExtractionRegEx': '',
        'extractVersionFromApk': false,
        autoDisabledSettingNoticesSetting: {
          extractVersionFromApkSetting: 'rangeUnsupported',
        },
      }, overrideSource: 'HTML');
      expect(autoDisabled[versionSourceSetting], 'apk');
      expect(autoDisabled[extractVersionFromApkSetting], true);

      final releaseDate = migrate('https://example.com/apps', {
        'releaseDateAsVersion': true,
        'versionExtractionRegEx': r'v(.+)',
      }, overrideSource: 'HTML');
      expect(releaseDate[versionSourceSetting], 'releaseDate');
    });

    test('migrates DirectAPKLink defaults and legacy off toggle', () {
      final defaultApk = migrate(
        'https://example.com/app.apk',
        {},
        overrideSource: 'DirectAPKLink',
      );
      expect(defaultApk[versionSourceSetting], 'apk');
      expect(defaultApk[installedVersionMatchSetting], 'off');

      final pseudo = migrate('https://example.com/app.apk', {
        extractVersionFromApkSetting: false,
      }, overrideSource: 'DirectAPKLink');
      expect(pseudo[versionSourceSetting], 'pseudo');
      expect(pseudo[installedVersionMatchSetting], 'off');
    });

    test('Codeberg keeps release-title mode', () {
      final settings = migrate('https://codeberg.org/user/repo', {
        'releaseTitleAsVersion': true,
      });
      expect(settings[versionSourceSetting], 'releaseTitle');
    });
  });

  group('version capabilities and plans', () {
    test('available sources match source type', () {
      expect(HTML().versionCapabilities.availableSources, [
        VersionSource.apk,
        VersionSource.regex,
        VersionSource.pseudo,
        VersionSource.releaseDate,
      ]);
      expect(DirectAPKLink().versionCapabilities.availableSources, [
        VersionSource.apk,
        VersionSource.pseudo,
      ]);
      expect(GitHub().versionCapabilities.availableSources, [
        VersionSource.source,
        VersionSource.releaseTitle,
        VersionSource.releaseDate,
      ]);
      expect(Farsroid().versionCapabilities.availableSources, [
        VersionSource.source,
        VersionSource.releaseTitle,
      ]);
      expect(Codeberg().versionCapabilities.supportsReleaseTitle, isTrue);
      expect(FDroid().versionCapabilities.nativeCodeMatching, isTrue);
    });

    test('resolves legacy settings without a versionSource key', () {
      expect(
        resolveVersionSource(HTML().versionCapabilities, {
          'versionExtractionRegEx': 'v(.+)',
        }),
        VersionSource.regex,
      );
      expect(
        resolveVersionSource(HTML().versionCapabilities, {
          extractVersionFromApkSetting: false,
        }),
        VersionSource.pseudo,
      );
      expect(
        resolveVersionSource(HTML().versionCapabilities, {
          'versionExtractionRegEx': '',
        }),
        VersionSource.apk,
      );
    });

    test('matching availability follows mode and trackOnly', () {
      final source = HTML();
      final apk = resolveVersionPlan(source.versionCapabilities, {
        versionSourceSetting: 'apk',
        installedVersionMatchSetting: 'name',
      });
      expect(apk.matchingAvailable, isTrue);
      expect(apk.matchingEnabled, isTrue);
      expect(apk.canChooseVersionCode, isTrue);

      for (final mode in ['pseudo', 'releaseDate']) {
        final plan = resolveVersionPlan(source.versionCapabilities, {
          versionSourceSetting: mode,
          installedVersionMatchSetting: 'name',
        });
        expect(plan.matchingAvailable, isFalse, reason: mode);
        expect(plan.matchingEnabled, isFalse, reason: mode);
      }

      final trackOnly = resolveVersionPlan(source.versionCapabilities, {
        versionSourceSetting: 'apk',
        installedVersionMatchSetting: 'name',
        'trackOnly': true,
      });
      expect(trackOnly.matchingAvailable, isFalse);
    });

    test('UI compare values drive match normalization and are stripped', () {
      final values = <String, dynamic>{
        versionSourceSetting: 'source',
        compareInstalledVersionSetting: true,
        installedVersionMatchChoiceSetting: 'code',
        'versionExtractionRegEx': r'\d+',
      };
      applyVersionUiValues(values, GitHub().versionCapabilities);
      expect(values[installedVersionMatchSetting], 'code');
      expect(values[versionDetectionSetting], true);
      expect(values[useVersionCodeAsOSVersionSetting], true);
      expect(
        versionUiOnlySettingKeys.any((key) => values.containsKey(key)),
        isFalse,
      );

      final off = <String, dynamic>{
        versionSourceSetting: 'source',
        compareInstalledVersionSetting: false,
        installedVersionMatchChoiceSetting: 'name',
      };
      applyVersionUiValues(off, GitHub().versionCapabilities);
      expect(off[installedVersionMatchSetting], 'off');
      expect(off[versionDetectionSetting], false);
      expect(off[useVersionCodeAsOSVersionSetting], false);
    });

    test('version code option is only offered where it can work', () {
      final github = GitHub().versionCapabilities;
      expect(
        resolveVersionPlan(github, {
          versionSourceSetting: 'source',
          'versionExtractionRegEx': '',
        }).canChooseVersionCode,
        isFalse,
      );
      expect(
        resolveVersionPlan(github, {
          versionSourceSetting: 'source',
          'versionExtractionRegEx': r'\d+',
        }).canChooseVersionCode,
        isTrue,
      );
      expect(
        resolveVersionPlan(FDroid().versionCapabilities, {
          versionSourceSetting: 'source',
        }).canChooseVersionCode,
        isTrue,
      );
    });

    test('source and reconciliation summaries are separate', () {
      final html = HTML().versionCapabilities;
      final apkSettings = {
        versionSourceSetting: 'apk',
        'defaultPseudoVersioningMethod': 'partialAPKHash',
        compareInstalledVersionSetting: false,
      };
      expect(
        versionSourceSummaryText(html, apkSettings),
        'versionSummaryFromApkFallback',
      );
      expect(
        versionReconcileSummaryText(html, apkSettings),
        'versionReconcileSummaryOff',
      );

      final dateSettings = {
        versionSourceSetting: 'releaseDate',
        compareInstalledVersionSetting: true,
      };
      expect(
        versionSourceSummaryText(html, dateSettings),
        contains('versionSummaryFromReleaseDate'),
      );
      expect(
        versionReconcileSummaryText(html, dateSettings),
        'versionReconcileSummaryReleaseDate',
      );
      expect(
        versionReconcileSummaryText(html, {
          versionSourceSetting: 'apk',
          compareInstalledVersionSetting: true,
          installedVersionMatchChoiceSetting: 'code',
        }),
        'versionReconcileSummaryCode',
      );
    });

    test('standard source uses source-specific naming', () {
      final github = GitHub();
      expect(github.versionCapabilities.standardSourceLabel, 'releaseTag');
      final items = github.combinedAppSpecificSettingFormItems
          .expand((row) => row)
          .toList();
      final picker =
          items.singleWhere((e) => e.key == versionSourceSetting)
              as GeneratedFormDropdown;
      final sourceOption = picker.opts!.firstWhere((e) => e.key == 'source');
      expect(sourceOption.value, contains('versionFromSourceName'));
      expect(
        versionSourceSummaryText(github.versionCapabilities, {
          versionSourceSetting: 'source',
        }),
        contains('versionSummaryFromSourceName'),
      );
      expect(
        versionSourceOptionLabel(
          FDroid().versionCapabilities,
          VersionSource.source,
        ),
        contains('versionFromSourceName'),
      );
    });
  });
}
