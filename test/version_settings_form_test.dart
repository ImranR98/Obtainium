import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/codeberg.dart';
import 'package:obtainium/app_sources/direct_apk_link.dart';
import 'package:obtainium/app_sources/farsroid.dart';
import 'package:obtainium/app_sources/fdroid.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/app_sources/html.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/models/version_plan.dart';

bool visible(GeneratedFormItem item, Map<String, dynamic> values) =>
    item.visibleWhen?.call(values) ?? true;

List<GeneratedFormItem> itemsFor(dynamic source) =>
    (source.combinedAppSpecificSettingFormItems
            as List<List<GeneratedFormItem>>)
        .expand((row) => row)
        .toList();

GeneratedFormItem itemFor(List<GeneratedFormItem> items, String key) =>
    items.singleWhere((item) => item.key == key);

void main() {
  test('HTML shows only controls for the selected version source', () {
    final items = itemsFor(HTML());
    final picker =
        itemFor(items, versionSourceSetting) as GeneratedFormDropdown;
    expect(picker.opts!.map((e) => e.key).toList(), [
      'apk',
      'regex',
      'pseudo',
      'releaseDate',
    ]);
    expect(items.any((e) => e.key == versionDetectionSetting), isFalse);
    expect(
      items.any((e) => e.key == useVersionCodeAsOSVersionSetting),
      isFalse,
    );
    expect(items.any((e) => e.key == extractVersionFromApkSetting), isFalse);

    final apkValues = {versionSourceSetting: 'apk'};
    final regexValues = {
      versionSourceSetting: 'regex',
      'versionExtractionRegEx': r'v(.+)',
    };
    final pseudoValues = {versionSourceSetting: 'pseudo'};
    final dateValues = {versionSourceSetting: 'releaseDate'};

    final versionRegex = itemFor(items, 'versionExtractionRegEx');
    final matchGroup = itemFor(items, 'matchGroupToUse');
    final wholePage = itemFor(items, 'versionExtractWholePage');
    final fallback = itemFor(items, 'defaultPseudoVersioningMethod');
    final compareSwitch = itemFor(items, compareInstalledVersionSetting);
    final releaseDateRegex = itemFor(items, 'releaseDateRegEx');

    expect(visible(versionRegex, apkValues), isFalse);
    expect(visible(versionRegex, versionValues(regexValues)), isTrue);
    expect(visible(matchGroup, versionValues(regexValues)), isTrue);
    expect(visible(wholePage, versionValues(regexValues)), isTrue);
    expect(visible(fallback, apkValues), isTrue);
    expect(
      (fallback as GeneratedFormDropdown).labelBuilder!(apkValues),
      'apkFallbackLabel',
    );
    expect(visible(fallback, regexValues), isFalse);
    expect(visible(fallback, pseudoValues), isTrue);
    expect(fallback.labelBuilder!(pseudoValues), 'pseudoVersioningMethod');
    expect(visible(compareSwitch, apkValues), isTrue);
    expect(visible(compareSwitch, pseudoValues), isFalse);
    expect(visible(compareSwitch, dateValues), isFalse);
    expect(
      (versionRegex as GeneratedFormTextField).requiredWhen!(
        versionValues(regexValues),
      ),
      isTrue,
    );
    expect(
      (releaseDateRegex as GeneratedFormTextField).requiredWhen!(dateValues),
      isTrue,
    );
    expect(releaseDateRegex.requiredWhen!(apkValues), isFalse);
    final header = items.firstWhere(
      (e) => e is GeneratedFormHeader && e.label == 'sectionVersion',
    );
    final summary = (header as GeneratedFormHeader).descriptionBuilder!(
      versionValues(apkValues),
    );
    expect(summary, contains('versionSummaryFromApkFallback'));
    expect(
      items.any(
        (e) =>
            e is GeneratedFormHeader &&
            e.label == 'sectionInstalledVersionMatching',
      ),
      isFalse,
    );
    final reconcileNote = itemFor(items, 'versionReconcileSummary');
    expect(
      (reconcileNote as GeneratedFormNote).textBuilder(
        versionValues(apkValues),
      ),
      'versionReconcileSummaryName',
    );
    expect(visible(reconcileNote, versionValues(dateValues)), isTrue);
    expect(
      reconcileNote.textBuilder(versionValues(dateValues)),
      'versionReconcileSummaryReleaseDate',
    );
    expect(compareSwitch.label, 'compareInstalledApp');
    expect((compareSwitch as GeneratedFormSwitch).helpTextKey, isNotNull);
  });

  test('HTML APK mode shows regex only after choosing regex mode', () {
    final items = itemsFor(HTML());
    final versionRegex = itemFor(items, 'versionExtractionRegEx');
    expect(
      visible(versionRegex, versionValues({versionSourceSetting: 'apk'})),
      isFalse,
    );
    expect(
      visible(
        versionRegex,
        versionValues({
          versionSourceSetting: 'regex',
          'versionExtractionRegEx': 'x',
        }),
      ),
      isTrue,
    );
  });

  test(
    'DirectAPKLink has only APK and pseudo modes and no compare controls',
    () {
      final source = DirectAPKLink();
      final items = itemsFor(source);
      final picker =
          itemFor(items, versionSourceSetting) as GeneratedFormDropdown;
      expect(picker.opts!.map((e) => e.key).toList(), ['apk', 'pseudo']);
      final fallback =
          itemFor(items, 'defaultPseudoVersioningMethod')
              as GeneratedFormDropdown;
      expect(fallback.opts!.map((e) => e.key).toList(), [
        'partialAPKHash',
        'ETag',
      ]);
      expect(
        items.any((e) => e.key == compareInstalledVersionSetting),
        isFalse,
      );
      expect(items.any((e) => e.key == 'versionReconcileSummary'), isFalse);
      expect(items.any((e) => e.key == 'versionExtractionRegEx'), isFalse);
    },
  );

  test('GitHub, Farsroid and Codeberg expose release-title mode', () {
    for (final source in [GitHub(), Farsroid(), Codeberg()]) {
      final items = itemsFor(source);
      final picker =
          itemFor(items, versionSourceSetting) as GeneratedFormDropdown;
      final optionKeys = picker.opts!.map((e) => e.key).toList();
      expect(optionKeys, contains('source'));
      expect(optionKeys, contains('releaseTitle'));
      if (source is! Farsroid) {
        expect(optionKeys, contains('releaseDate'));
      }
      expect(
        source.additionalSourceAppSpecificSettingFormItems
            .expand((row) => row)
            .any((e) => e.key == 'releaseTitleAsVersion'),
        isFalse,
      );
    }
  });

  test(
    'standard source shows optional regex only when configured or expanded',
    () {
      final items = itemsFor(GitHub());
      final advanced = itemFor(items, versionExtractionAdvancedSetting);
      final versionRegex = itemFor(items, 'versionExtractionRegEx');
      final baseValues = versionValues({versionSourceSetting: 'source'});
      expect(visible(advanced, baseValues), isTrue);
      expect(visible(versionRegex, baseValues), isFalse);
      expect(
        visible(versionRegex, {
          ...baseValues,
          versionExtractionAdvancedSetting: true,
        }),
        isTrue,
      );
      expect(
        visible(versionRegex, {
          ...baseValues,
          'versionExtractionRegEx': r'\d+',
        }),
        isTrue,
      );
      expect(
        visible(advanced, {...baseValues, 'versionExtractionRegEx': r'\d+'}),
        isFalse,
      );
      expect(
        visible(versionRegex, {
          versionSourceSetting: 'releaseDate',
          'versionExtractionRegEx': r'\d+',
        }),
        isFalse,
      );
      expect(advanced.transient, isTrue);
    },
  );

  test('compare using version code is offered only where meaningful', () {
    final github = itemsFor(GitHub());
    final githubChoice = itemFor(github, installedVersionMatchChoiceSetting);
    final githubBase = versionValues({
      versionSourceSetting: 'source',
      compareInstalledVersionSetting: true,
    });
    expect(visible(githubChoice, githubBase), isFalse);
    expect(
      visible(githubChoice, {...githubBase, 'versionExtractionRegEx': r'\d+'}),
      isTrue,
    );
    final fdroid = itemsFor(FDroid());
    final fdroidChoice = itemFor(fdroid, installedVersionMatchChoiceSetting);
    expect(visible(fdroidChoice, githubBase), isTrue);
    final html = itemsFor(HTML());
    final htmlChoice = itemFor(html, installedVersionMatchChoiceSetting);
    expect(
      visible(
        htmlChoice,
        versionValues({
          versionSourceSetting: 'apk',
          compareInstalledVersionSetting: true,
        }),
      ),
      isTrue,
    );
  });

  test('compare switch and note follow track-only and unavailable modes', () {
    final items = itemsFor(GitHub());
    final compareSwitch = itemFor(items, compareInstalledVersionSetting);
    final trackOnlyValues = versionValues({
      versionSourceSetting: 'source',
      'trackOnly': true,
    });
    expect(visible(compareSwitch, trackOnlyValues), isFalse);
    final reconcileNote = itemFor(items, 'versionReconcileSummary');
    expect(
      (reconcileNote as GeneratedFormNote).textBuilder(trackOnlyValues),
      'versionReconcileSummaryTrackOnly',
    );
    expect(visible(reconcileNote, trackOnlyValues), isTrue);
  });

  test('version code helper only appears when Version code is selected', () {
    final items = itemsFor(FDroid());
    final choice =
        itemFor(items, installedVersionMatchChoiceSetting)
            as GeneratedFormDropdown;
    expect(
      choice.subtitleBuilder!({
        installedVersionMatchChoiceSetting: 'name',
        versionSourceSetting: 'source',
      }),
      isNull,
    );
    expect(
      choice.subtitleBuilder!({
        installedVersionMatchChoiceSetting: 'code',
        versionSourceSetting: 'source',
      }),
      'compareUsingCodeNativeSubtitle',
    );
  });

  test('form defaults exclude transient UI keys', () {
    for (final source in [HTML(), GitHub(), DirectAPKLink()]) {
      final defaults = getDefaultValuesFromFormItems(
        source.combinedAppSpecificSettingFormItems,
      );
      expect(
        defaults.keys.any((key) => versionUiOnlySettingKeys.contains(key)),
        isFalse,
      );
    }
  });

  test('HTML release-date summary hints at the required date regex', () {
    final items = itemsFor(HTML());
    final header = items.firstWhere(
      (e) => e is GeneratedFormHeader && e.label == 'sectionVersion',
    );
    final summary = (header as GeneratedFormHeader).descriptionBuilder!(
      versionValues({versionSourceSetting: 'releaseDate'}),
    );
    expect(summary, contains('versionSummaryReleaseDateNeedsRegex'));
    final withRegex = header.descriptionBuilder!(
      versionValues({
        versionSourceSetting: 'releaseDate',
        'releaseDateRegEx': r'Released (.*)',
      }),
    );
    expect(withRegex, isNot(contains('versionSummaryReleaseDateNeedsRegex')));
  });

  test('HTML release date settings come directly after Version', () {
    final items = itemsFor(HTML());
    int indexOfKey(String key) => items.indexWhere((item) => item.key == key);
    int indexOfHeader(String label) => items.indexWhere(
      (item) => item is GeneratedFormHeader && item.label == label,
    );
    expect(
      indexOfHeader('sectionVersion'),
      lessThan(indexOfHeader('releaseDate')),
    );
    expect(
      indexOfHeader('releaseDate'),
      greaterThan(indexOfKey(versionSourceSetting)),
    );
    expect(
      indexOfKey('releaseDateRegEx'),
      greaterThan(indexOfKey('defaultPseudoVersioningMethod')),
    );
    expect(
      indexOfHeader('releaseDate'),
      lessThan(indexOfHeader('sectionApkSelection')),
    );
    expect(
      indexOfKey('releaseDateRegEx'),
      lessThan(indexOfHeader('sectionApkSelection')),
    );
  });

  test('GitHub names its source after the release tag', () {
    final source = GitHub();
    expect(source.versionCapabilities.standardSourceLabel, 'releaseTag');
    final items = itemsFor(source);
    final picker =
        itemFor(items, versionSourceSetting) as GeneratedFormDropdown;
    final option = picker.opts!.firstWhere((e) => e.key == 'source');
    expect(option.value, contains('versionFromSourceName'));
  });
}

Map<String, dynamic> versionValues(Map<String, dynamic> values) {
  final result = Map<String, dynamic>.from(values);
  result.putIfAbsent(compareInstalledVersionSetting, () => true);
  result.putIfAbsent(installedVersionMatchChoiceSetting, () => 'name');
  return result;
}
