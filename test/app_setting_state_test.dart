import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/models/typed_settings.dart';

App appWithSettings(Map<String, dynamic> settings) {
  return App(
    id: 'com.example.app',
    url: 'https://example.com/app',
    author: 'example',
    name: 'App',
    installedVersion: '1.0',
    latestVersion: '1.0',
    preferredApkIndex: 0,
    additionalSettings: settings,
  );
}

void main() {
  group('APK version extraction default', () {
    test('is enabled when the setting is missing', () {
      expect(apkVersionExtractionEnabled(const TypedSettings({})), isTrue);
    });

    test('honors explicit true and false values', () {
      expect(
        apkVersionExtractionEnabled(
          const TypedSettings({extractVersionFromApkSetting: true}),
        ),
        isTrue,
      );
      expect(
        apkVersionExtractionEnabled(
          const TypedSettings({extractVersionFromApkSetting: false}),
        ),
        isFalse,
      );
    });
  });

  group('installed version matching', () {
    test('defaults to version name and reads legacy settings', () {
      expect(
        installedVersionMatchOf(const TypedSettings({})),
        InstalledVersionMatch.name,
      );
      expect(
        installedVersionMatchOf(
          const TypedSettings({versionDetectionSetting: false}),
        ),
        InstalledVersionMatch.off,
      );
      expect(
        installedVersionMatchOf(
          const TypedSettings({useVersionCodeAsOSVersionSetting: true}),
        ),
        InstalledVersionMatch.code,
      );
    });

    test('prefers the new setting over legacy values', () {
      expect(
        installedVersionMatchOf(
          const TypedSettings({
            installedVersionMatchSetting: 'code',
            versionDetectionSetting: false,
          }),
        ),
        InstalledVersionMatch.code,
      );
    });

    test('writing a match keeps legacy keys in sync', () {
      final settings = <String, dynamic>{};
      setInstalledVersionMatch(settings, InstalledVersionMatch.off);

      expect(settings[installedVersionMatchSetting], 'off');
      expect(settings[versionDetectionSetting], false);
      expect(settings[useVersionCodeAsOSVersionSetting], false);
    });
  });

  group('auto-disabled setting notices', () {
    test('adds, reads, and removes a notice', () {
      final settings = <String, dynamic>{};

      addAutoDisabledSettingNotice(
        settings,
        extractVersionFromApkSetting,
        'rangeUnsupported',
      );
      expect(
        autoDisabledSettingNotices(settings)[extractVersionFromApkSetting],
        'rangeUnsupported',
      );

      removeAutoDisabledSettingNotice(settings, extractVersionFromApkSetting);
      expect(autoDisabledSettingNotices(settings), isEmpty);
      expect(settings.containsKey(autoDisabledSettingNoticesSetting), isFalse);
    });
  });

  test('auto-disabling version detection records a notice', () {
    final app = appWithSettings({versionDetectionSetting: true});

    final disabled = autoDisableVersionDetection(app);

    expect(disabled.settings.getBool(versionDetectionSetting), isFalse);
    expect(
      autoDisabledSettingNotices(
        disabled.additionalSettings,
      )[versionDetectionSetting],
      versionFormatMismatchReason,
    );
  });

  group('active auto-disabled notices', () {
    App appWithNotice({
      bool extractEnabled = true,
      bool releaseDateAsVersion = false,
      bool versionDetection = true,
    }) {
      final settings = <String, dynamic>{
        extractVersionFromApkSetting: extractEnabled,
        'releaseDateAsVersion': releaseDateAsVersion,
        versionDetectionSetting: versionDetection,
      };
      addAutoDisabledSettingNotice(
        settings,
        extractVersionFromApkSetting,
        'rangeUnsupported',
      );
      addAutoDisabledSettingNotice(
        settings,
        versionDetectionSetting,
        versionFormatMismatchReason,
      );
      return appWithSettings(settings);
    }

    test('shows extraction fallback but hides enabled matching notice', () {
      final notices = activeAutoDisabledSettingNotices(appWithNotice());
      expect(notices[extractVersionFromApkSetting], 'rangeUnsupported');
      expect(notices.containsKey(versionDetectionSetting), isFalse);
    });

    test('shows notices for disabled settings', () {
      final notices = activeAutoDisabledSettingNotices(
        appWithNotice(extractEnabled: false, versionDetection: false),
      );
      expect(notices[extractVersionFromApkSetting], 'rangeUnsupported');
      expect(notices[versionDetectionSetting], versionFormatMismatchReason);
    });

    test('hides notices when pseudo-version only is selected', () {
      final app = appWithSettings({
        versionSourceSetting: 'pseudo',
        extractVersionFromApkSetting: false,
        versionDetectionSetting: false,
      });
      addAutoDisabledSettingNotice(
        app.additionalSettings,
        extractVersionFromApkSetting,
        'rangeUnsupported',
      );
      addAutoDisabledSettingNotice(
        app.additionalSettings,
        versionDetectionSetting,
        versionFormatMismatchReason,
      );
      expect(activeAutoDisabledSettingNotices(app), isEmpty);
    });

    test('hides version notices when release date is the version', () {
      final notices = activeAutoDisabledSettingNotices(
        appWithNotice(
          extractEnabled: false,
          releaseDateAsVersion: true,
          versionDetection: false,
        ),
      );
      expect(notices, isEmpty);
    });
  });

  group('isVersionPseudo', () {
    test('treats track-only and release-date versions as pseudo', () {
      expect(isVersionPseudo(appWithSettings({'trackOnly': true})), isTrue);
      expect(
        isVersionPseudo(appWithSettings({'releaseDateAsVersion': true})),
        isTrue,
      );
    });

    test('prefers the persisted version state', () {
      expect(
        isVersionPseudo(
          appWithSettings({
            versionDetectionSetting: false,
            latestVersionIsPseudoSetting: false,
          }),
        ),
        isFalse,
      );
      expect(
        isVersionPseudo(
          appWithSettings({
            versionDetectionSetting: true,
            latestVersionIsPseudoSetting: true,
          }),
        ),
        isTrue,
      );
    });

    test('falls back to version detection when no state is persisted', () {
      expect(
        isVersionPseudo(appWithSettings({versionDetectionSetting: false})),
        isTrue,
      );
      expect(
        isVersionPseudo(appWithSettings({versionDetectionSetting: true})),
        isFalse,
      );
    });
  });
}
