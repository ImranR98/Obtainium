import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/services/version_service.dart';
import 'package:obtainium/utils/min_update_age.dart';

App _app({
  required String latestVersion,
  String? installedVersion,
  DateTime? releaseDate,
  String? changeLog,
  String? releaseUrl,
  List<MapEntry<String, String>> apkUrls = const [],
  List<MapEntry<String, String>> otherAssetUrls = const [],
  int? apkSizeBytes,
  Map<String, dynamic> additionalSettings = const {},
}) => App(
  id: 'com.example.app',
  url: 'https://example.com/app',
  author: 'Author',
  name: 'App',
  installedVersion: installedVersion,
  latestVersion: latestVersion,
  apkUrls: apkUrls,
  otherAssetUrls: otherAssetUrls,
  preferredApkIndex: 0,
  additionalSettings: additionalSettings,
  releaseDate: releaseDate,
  changeLog: changeLog,
  releaseUrl: releaseUrl,
  apkSizeBytes: apkSizeBytes,
);

void main() {
  group('isReleaseTooYoung', () {
    final now = DateTime(2026, 9, 12, 12);

    test('true when younger than the minimum age', () {
      expect(isReleaseTooYoung(DateTime(2026, 9, 7), 14, now: now), isTrue);
    });

    test('false when old enough', () {
      expect(isReleaseTooYoung(DateTime(2026, 8, 28), 14, now: now), isFalse);
    });

    test('false without a release date', () {
      expect(isReleaseTooYoung(null, 14, now: now), isFalse);
    });

    test('false when the minimum age is disabled', () {
      expect(isReleaseTooYoung(DateTime(2026, 9, 11), 0, now: now), isFalse);
    });
  });

  group('effectiveMinUpdateAgeDays', () {
    test('uses a per-app override', () async {
      expect(await effectiveMinUpdateAgeDays({'minimumUpdateAgeDays': '7'}), 7);
    });
  });

  group('rejectsTooYoungRelease', () {
    const placeholder = [MapEntry('placeholder', 'placeholder')];
    const realApk = [MapEntry('app.apk', 'https://example.com/1.0/app.apk')];

    test('true when adding an app', () {
      expect(rejectsTooYoungRelease(null, trackOnly: false), isTrue);
    });

    test('true for an app that only has the placeholder APK URL', () {
      final imported = _app(latestVersion: 'unknown', apkUrls: placeholder);
      expect(hasPlaceholderApkUrls(imported), isTrue);
      expect(rejectsTooYoungRelease(imported, trackOnly: false), isTrue);
    });

    test('false for an app that has a release', () {
      final current = _app(latestVersion: '1.0', apkUrls: realApk);
      expect(hasPlaceholderApkUrls(current), isFalse);
      expect(rejectsTooYoungRelease(current, trackOnly: false), isFalse);
    });

    test('false for track-only apps', () {
      final imported = _app(latestVersion: 'unknown', apkUrls: placeholder);
      expect(rejectsTooYoungRelease(null, trackOnly: true), isFalse);
      expect(rejectsTooYoungRelease(imported, trackOnly: true), isFalse);
    });
  });

  group('applyMinAgeSuppression', () {
    test('keeps the current version, date, changelog and APK URLs', () {
      final current = _app(
        latestVersion: '0.12.6',
        releaseDate: DateTime(2026, 8, 28),
        changeLog: 'old',
        apkSizeBytes: 111,
        apkUrls: const [
          MapEntry('old.apk', 'https://example.com/0.12.6/old.apk'),
        ],
      );
      final fetched = _app(
        latestVersion: '0.12.8',
        releaseDate: DateTime(2026, 9, 7),
        changeLog: 'new',
        apkSizeBytes: 222,
        apkUrls: const [
          MapEntry('new.apk', 'https://example.com/0.12.8/new.apk'),
        ],
      );
      final result = applyMinAgeSuppression(current, fetched);
      expect(result.latestVersion, '0.12.6');
      expect(result.releaseDate, DateTime(2026, 8, 28));
      expect(result.changeLog, 'old');
      expect(result.apkSizeBytes, 111);
      expect(result.apkUrls.single.key, 'old.apk');
      expect(result.apkUrls.single.value, 'https://example.com/0.12.6/old.apk');
      // Non-release metadata still comes from the fetch.
      expect(result.name, fetched.name);
    });
  });

  group('fetchedReleaseIsOlderThanInstalled', () {
    test('true when the fetched release is older than the installed one', () {
      final current = _app(latestVersion: 'v0.5.9', installedVersion: 'v0.5.9');
      final fetched = _app(latestVersion: 'v0.5.8');
      expect(fetchedReleaseIsOlderThanInstalled(current, fetched), isTrue);
    });

    test('false when the fetched release is newer than the installed one', () {
      final current = _app(latestVersion: '1.0.0', installedVersion: '1.0.0');
      final fetched = _app(latestVersion: '1.0.1');
      expect(fetchedReleaseIsOlderThanInstalled(current, fetched), isFalse);
    });

    test('false when nothing is installed', () {
      final current = _app(latestVersion: '1.0.0');
      final fetched = _app(latestVersion: '0.9.0');
      expect(fetchedReleaseIsOlderThanInstalled(current, fetched), isFalse);
    });

    test('false when the versions cannot be ordered numerically', () {
      final current = _app(
        latestVersion: 'release-one',
        installedVersion: 'release-one',
      );
      final fetched = _app(latestVersion: 'release-two');
      expect(fetchedReleaseIsOlderThanInstalled(current, fetched), isFalse);
    });
  });

  group('fetchedReleaseIsOlderThanInstalled with pseudo-versions', () {
    App current(Map<String, dynamic> settings) => _app(
      latestVersion: 'v0.5.9',
      installedVersion: 'v0.5.9',
      additionalSettings: settings,
    );
    App fetched(Map<String, dynamic> settings) => _app(
      latestVersion: 'v0.5.8',
      installedVersion: 'v0.5.9',
      additionalSettings: settings,
    );

    final pseudoModes = <String, Map<String, dynamic>>{
      'track-only': {'trackOnly': true},
      'pseudo version source': {'versionSource': 'pseudo'},
      'release-date version source': {'versionSource': 'releaseDate'},
      'version detection off': {'versionDetection': false},
    };
    pseudoModes.forEach((name, settings) {
      test('false for $name', () {
        expect(
          fetchedReleaseIsOlderThanInstalled(
            current(settings),
            fetched(settings),
          ),
          isFalse,
        );
      });
    });

    test('false when the fetched version is an auto-fallback pseudo', () {
      expect(
        fetchedReleaseIsOlderThanInstalled(
          current(const {}),
          fetched({latestVersionIsPseudoSetting: true}),
        ),
        isFalse,
      );
    });

    test('false when leaving pseudo mode for a real version', () {
      expect(
        fetchedReleaseIsOlderThanInstalled(
          current({latestVersionIsPseudoSetting: true}),
          fetched({latestVersionIsPseudoSetting: false}),
        ),
        isFalse,
      );
    });

    test('false across track-only transitions', () {
      expect(
        fetchedReleaseIsOlderThanInstalled(
          current({'trackOnly': true}),
          fetched(const {}),
        ),
        isFalse,
      );
      expect(
        fetchedReleaseIsOlderThanInstalled(
          current(const {}),
          fetched({'trackOnly': true}),
        ),
        isFalse,
      );
    });
  });

  group('shouldSuppressForMinAge', () {
    final now = DateTime(2026, 9, 12, 12);
    bool suppress(
      App current,
      App fetched, {
      int minAgeDays = 14,
      bool hideDowngrades = true,
    }) => shouldSuppressForMinAge(
      currentApp: current,
      fetchedApp: fetched,
      minAgeDays: minAgeDays,
      hideDowngrades: hideDowngrades,
      now: now,
    );

    test('true for an older fetched release under a minimum age', () {
      final current = _app(
        latestVersion: 'v0.5.9',
        installedVersion: 'v0.5.9',
      );
      expect(suppress(current, _app(latestVersion: 'v0.5.8')), isTrue);
    });

    test('true when stale stored latest equals the fetched older release', () {
      final current = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
      );
      expect(suppress(current, _app(latestVersion: 'v0.5.8')), isTrue);
    });

    test('false for an older fetched release without a minimum age', () {
      final current = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
      );
      expect(
        suppress(current, _app(latestVersion: 'v0.5.8'), minAgeDays: 0),
        isFalse,
      );
    });

    test('false for an older fetched release when downgrades are shown', () {
      final current = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
      );
      expect(
        suppress(
          current,
          _app(latestVersion: 'v0.5.8'),
          hideDowngrades: false,
        ),
        isFalse,
      );
    });

    test('true for a too-young newer release', () {
      final current = _app(latestVersion: '1.0.0', installedVersion: '1.0.0');
      final fetched = _app(
        latestVersion: '1.1.0',
        releaseDate: DateTime(2026, 9, 11),
      );
      expect(suppress(current, fetched), isTrue);
    });

    test('false for an old-enough newer release', () {
      final current = _app(latestVersion: '1.0.0', installedVersion: '1.0.0');
      final fetched = _app(
        latestVersion: '1.1.0',
        releaseDate: DateTime(2026, 8, 1),
      );
      expect(suppress(current, fetched), isFalse);
    });

    test('false when the fetched latest is unchanged and not stale', () {
      final current = _app(latestVersion: '1.0.0', installedVersion: '1.0.0');
      final fetched = _app(
        latestVersion: '1.0.0',
        releaseDate: DateTime(2026, 9, 11),
      );
      expect(suppress(current, fetched), isFalse);
    });
  });

  group('stale stored metadata repair', () {
    App staleCurrent() => _app(
      latestVersion: 'v0.5.8',
      installedVersion: 'v0.5.9',
      releaseDate: DateTime(2026, 8, 1),
      changeLog: 'old',
      releaseUrl: 'https://example.com/v0.5.8',
      apkSizeBytes: 111,
      apkUrls: const [
        MapEntry('old.apk', 'https://example.com/v0.5.8/old.apk'),
      ],
      otherAssetUrls: const [
        MapEntry('notes.txt', 'https://example.com/v0.5.8/notes.txt'),
      ],
    );

    test('repairs latest to installed and clears the older release', () {
      final fetched = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
        releaseDate: DateTime(2026, 8, 1),
        changeLog: 'old',
        releaseUrl: 'https://example.com/v0.5.8',
        apkSizeBytes: 111,
        apkUrls: const [
          MapEntry('old.apk', 'https://example.com/v0.5.8/old.apk'),
        ],
      );
      final result = applyMinAgeSuppression(staleCurrent(), fetched);
      expect(result.latestVersion, 'v0.5.9');
      expect(result.installedVersion, 'v0.5.9');
      expect(result.apkUrls, isEmpty);
      expect(result.otherAssetUrls, isEmpty);
      expect(result.releaseDate, isNull);
      expect(result.changeLog, isNull);
      expect(result.releaseUrl, isNull);
      expect(result.apkSizeBytes, isNull);
      expect(isAppUpdateable(result, SettingsProvider()), isFalse);
    });

    test('repairs stale metadata when a newer release is too young', () {
      final fetched = _app(
        latestVersion: 'v0.6.0',
        installedVersion: 'v0.5.9',
        releaseDate: DateTime(2026, 9, 11),
        apkUrls: const [
          MapEntry('new.apk', 'https://example.com/v0.6.0/new.apk'),
        ],
      );
      final result = applyMinAgeSuppression(staleCurrent(), fetched);
      expect(result.latestVersion, 'v0.5.9');
      expect(result.apkUrls, isEmpty);
      expect(isAppUpdateable(result, SettingsProvider()), isFalse);
    });

    test('keeps the older release when downgrades are shown', () {
      final fetched = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
      );
      final result = applyMinAgeSuppression(
        staleCurrent(),
        fetched,
        hideDowngrades: false,
      );
      expect(result.latestVersion, 'v0.5.8');
      expect(result.apkUrls.single.value, contains('v0.5.8'));
    });

    test('does not repair pseudo-version metadata', () {
      final current = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
        additionalSettings: {'trackOnly': true},
        apkUrls: const [
          MapEntry('old.apk', 'https://example.com/v0.5.8/old.apk'),
        ],
      );
      final fetched = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
        additionalSettings: {'trackOnly': true},
      );
      final result = applyMinAgeSuppression(current, fetched);
      expect(result.latestVersion, 'v0.5.8');
      expect(result.apkUrls.single.value, contains('v0.5.8'));
    });

    test('keeps the installed release APK when stored latest is current', () {
      final current = _app(
        latestVersion: 'v0.5.9',
        installedVersion: 'v0.5.9',
        apkUrls: const [
          MapEntry('app.apk', 'https://example.com/v0.5.9/app.apk'),
        ],
      );
      final fetched = _app(
        latestVersion: 'v0.5.8',
        installedVersion: 'v0.5.9',
        apkUrls: const [
          MapEntry('old.apk', 'https://example.com/v0.5.8/old.apk'),
        ],
      );
      final result = applyMinAgeSuppression(current, fetched);
      expect(result.latestVersion, 'v0.5.9');
      expect(result.apkUrls.single.value, contains('v0.5.9'));
      expect(isAppUpdateable(result, SettingsProvider()), isFalse);
    });
  });
}
