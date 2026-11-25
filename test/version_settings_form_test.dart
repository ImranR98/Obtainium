import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/direct_apk_link.dart';
import 'package:obtainium/app_sources/farsroid.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/app_sources/html.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/models/app.dart';

void main() {
  List<GeneratedFormItem> flatKeys(HTML source) =>
      source.combinedAppSpecificSettingFormItems.expand((row) => row).toList();

  int keyIndex(List<GeneratedFormItem> items, String key) =>
      items.indexWhere((item) => item.key == key);

  test('HTML groups all version settings in one section', () {
    final items = flatKeys(HTML());

    expect(keyIndex(items, 'versionExtractWholePage'), greaterThan(-1));
    expect(keyIndex(items, 'extractVersionFromApk'), greaterThan(-1));
    expect(keyIndex(items, 'defaultPseudoVersioningMethod'), greaterThan(-1));
    expect(keyIndex(items, installedVersionMatchSetting), greaterThan(-1));
    expect(keyIndex(items, versionDetectionSetting), -1);
    expect(keyIndex(items, useVersionCodeAsOSVersionSetting), -1);

    expect(
      keyIndex(items, 'versionExtractWholePage') <
          keyIndex(items, 'extractVersionFromApk'),
      isTrue,
    );
    expect(
      keyIndex(items, 'extractVersionFromApk') <
          keyIndex(items, installedVersionMatchSetting),
      isTrue,
    );

    final apkSwitch =
        items.singleWhere((item) => item.key == extractVersionFromApkSetting)
            as GeneratedFormSwitch;
    final pseudoDropdown =
        items.singleWhere((item) => item.key == 'defaultPseudoVersioningMethod')
            as GeneratedFormDropdown;
    expect(apkSwitch.subtitle, isNotNull);
    expect(pseudoDropdown.subtitle, isNotNull);
  });

  test('DirectAPKLink shows the disabled matching choice', () {
    final source = DirectAPKLink();
    final items = source.combinedAppSpecificSettingFormItems
        .expand((row) => row)
        .toList();

    final matching =
        items.singleWhere((item) => item.key == installedVersionMatchSetting)
            as GeneratedFormDropdown;
    expect(matching.disabled, isTrue);
    expect(matching.value, InstalledVersionMatch.off.name);
    expect(keyIndex(items, 'versionExtractionRegEx'), -1);
    expect(keyIndex(items, extractVersionFromApkSetting), greaterThan(-1));
    expect(keyIndex(items, 'defaultPseudoVersioningMethod'), greaterThan(-1));
  });

  test(
    'GitHub and Farsroid expose releaseTitleAsVersion in the version group',
    () {
      for (final source in [GitHub(), Farsroid()]) {
        final items = source.combinedAppSpecificSettingFormItems
            .expand((row) => row)
            .toList();
        final titleSetting = items.singleWhere(
          (item) => item.key == 'releaseTitleAsVersion',
        );
        expect(titleSetting, isA<GeneratedFormSwitch>());
        expect(
          keyIndex(items, 'releaseTitleAsVersion') <
              keyIndex(items, installedVersionMatchSetting),
          isTrue,
        );
        expect(
          source.additionalSourceAppSpecificSettingFormItems
              .expand((row) => row)
              .any((item) => item.key == 'releaseTitleAsVersion'),
          isFalse,
        );
      }
    },
  );
}
