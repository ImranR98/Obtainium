import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/utils/deep_link_actions.dart';

void main() {
  DeepLinkChange? change(String link) => deepLinkChange(Uri.parse(link));

  Matcher throwsParseError(DeepLinkParseErrorKind kind) => throwsA(
    isA<DeepLinkParseException>().having((e) => e.kind, 'kind', kind),
  );

  group('deepLinkChange', () {
    test('every settings link needs confirmation', () {
      expect(
        change('obtainium://settings/installer?mode=shizuku'),
        DeepLinkChange.settings,
      );
      expect(
        change('obtainium://settings/background?enabled=false'),
        DeepLinkChange.settings,
      );
      expect(
        change('obtainium://settings/updates?interval=720'),
        DeepLinkChange.settings,
      );
      expect(change('obtainium://settings'), DeepLinkChange.settings);
    });

    test('update/all installs by default', () {
      expect(change('obtainium://update/all'), DeepLinkChange.install);
      expect(
        change('obtainium://update/all?autoInstall=true&headless=true'),
        DeepLinkChange.install,
      );
      expect(change('obtainium://update/update'), DeepLinkChange.install);
    });

    test('update/all with autoInstall=false only checks', () {
      expect(change('obtainium://update/all?autoInstall=false'), isNull);
    });

    test('specific-app update installs only when asked', () {
      expect(change('obtainium://update?appId=a.b,c.d'), isNull);
      expect(
        change('obtainium://update?appId=a.b&autoInstall=true'),
        DeepLinkChange.install,
      );
    });

    test('read-only actions need no confirmation', () {
      expect(change('obtainium://refresh'), isNull);
      expect(change('obtainium://open?id=a.b'), isNull);
      expect(change('obtainium://add/https://github.com/a/b'), isNull);
    });
  });

  test('deepLinkAutoInstall matches the gate', () {
    for (final link in [
      'obtainium://update/all',
      'obtainium://update/all?autoInstall=false',
      'obtainium://update?appId=x',
      'obtainium://update?appId=x&autoInstall=true',
    ]) {
      final uri = Uri.parse(link);
      expect(
        deepLinkAutoInstall(uri),
        deepLinkChange(uri) == DeepLinkChange.install,
        reason: link,
      );
    }
  });

  group('deepLinkShouldExit', () {
    test('never exits unconfirmed links even with headless or exit', () {
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://update?headless=true'),
          confirmed: false,
        ),
        isFalse,
      );
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://update?exit=true'),
          confirmed: false,
        ),
        isFalse,
      );
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://update/all?autoInstall=false&headless=true'),
          confirmed: false,
        ),
        isFalse,
      );
    });

    test('respects headless, exit, and update/all default when confirmed', () {
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://update/all'),
          confirmed: true,
        ),
        isTrue,
      );
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://update/all?headless=false'),
          confirmed: true,
        ),
        isFalse,
      );
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://update/all?exit=false'),
          confirmed: true,
        ),
        isFalse,
      );
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://settings/installer?mode=shizuku'),
          confirmed: true,
        ),
        isFalse,
      );
      expect(
        deepLinkShouldExit(
          Uri.parse(
            'obtainium://settings/installer?mode=shizuku&headless=true',
          ),
          confirmed: true,
        ),
        isTrue,
      );
      expect(
        deepLinkShouldExit(
          Uri.parse('obtainium://settings/installer?mode=shizuku&exit=true'),
          confirmed: true,
        ),
        isTrue,
      );
    });
  });

  group('resolveDeepLinkInstallIds', () {
    test('returns all pending installed IDs when no specificIds given', () {
      expect(resolveDeepLinkInstallIds(pendingInstalledIds: ['a', 'b', 'c']), [
        'a',
        'b',
        'c',
      ]);
    });

    test(
      'intersects pending installed IDs with specificIds to include already-detected updates and exclude uninstalled apps',
      () {
        expect(
          resolveDeepLinkInstallIds(
            pendingInstalledIds: ['already.detected', 'other.app'],
            specificIds: ['already.detected', 'not.installed', 'failed.check'],
          ),
          ['already.detected'],
        );
      },
    );
  });

  group('parseDeepLinkUpdate', () {
    test('parses defaults and aliases', () {
      final all = parseDeepLinkUpdate(Uri.parse('obtainium://update/all'));
      expect(all.isAll, isTrue);
      expect(all.forceAll, isTrue);
      expect(all.autoInstall, isTrue);
      expect(all.silentOnly, isFalse);
      expect(all.hasSpecificIds, isFalse);

      final specific = parseDeepLinkUpdate(
        Uri.parse(
          'obtainium://update?appId=a.b,c.d&autoInstall=true&forceAll=false&silent=true',
        ),
      );
      expect(specific.isAll, isFalse);
      expect(specific.hasSpecificIds, isTrue);
      expect(specific.specificIds, ['a.b', 'c.d']);
      expect(specific.autoInstall, isTrue);
      expect(specific.forceAll, isFalse);
      expect(specific.silentOnly, isTrue);
    });

    test('rejects invalid booleans and unknown paths', () {
      expect(
        () => parseDeepLinkUpdate(Uri.parse('obtainium://update/bogus')),
        throwsParseError(DeepLinkParseErrorKind.unknown),
      );
      expect(
        () =>
            parseDeepLinkUpdate(Uri.parse('obtainium://update?autoInstall=1')),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkUpdate(Uri.parse('obtainium://update?forceAll=yes')),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkUpdate(Uri.parse('obtainium://update?silentOnly=1')),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkUpdate(Uri.parse('obtainium://update?headless=1')),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
    });
  });

  group('parseDeepLinkSettings', () {
    test('parses installer and installmethod', () {
      final req = parseDeepLinkSettings(
        Uri.parse('obtainium://settings/installmethod?mode=shizuku'),
      );
      expect(req.section, DeepLinkSettingsSection.installer);
      expect(req.installerMode, InstallerMode.shizuku);

      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/installer?mode=bogus'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () =>
            parseDeepLinkSettings(Uri.parse('obtainium://settings/installer')),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
    });

    test('parses background params strictly and prefers new guard names', () {
      final req = parseDeepLinkSettings(
        Uri.parse(
          'obtainium://settings/background?enabled=true&bgGuardOnWiFi=nothing&wifiOnly=true&chargingOnly=false',
        ),
      );
      expect(req.section, DeepLinkSettingsSection.background);
      expect(req.enableBackgroundUpdates, isTrue);
      expect(req.bgGuardOnWiFi, BgGuardMode.nothing);
      expect(req.bgGuardWhileCharging, BgGuardMode.checksAndUpdates);

      final legacy = parseDeepLinkSettings(
        Uri.parse(
          'obtainium://settings/background?wifiOnly=true&chargingOnly=true',
        ),
      );
      expect(legacy.bgGuardOnWiFi, BgGuardMode.checksOnly);
      expect(legacy.bgGuardWhileCharging, BgGuardMode.checksOnly);
    });

    test('rejects invalid or empty background settings', () {
      expect(
        () =>
            parseDeepLinkSettings(Uri.parse('obtainium://settings/background')),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/background?unknown=true'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/background?enabled=1'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/background?bgGuardOnWiFi=invalid'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/background?wifiOnly=1'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
    });

    test('parses update settings strictly', () {
      final req = parseDeepLinkSettings(
        Uri.parse(
          'obtainium://settings/updates?interval=720&checkOnStart=true&parallel=false',
        ),
      );
      expect(req.section, DeepLinkSettingsSection.updates);
      expect(req.updateInterval, 720);
      expect(req.checkOnStart, isTrue);
      expect(req.parallelDownloads, isFalse);

      final disabled = parseDeepLinkSettings(
        Uri.parse('obtainium://settings/updates?interval=0'),
      );
      expect(disabled.updateInterval, 0);
    });

    test('rejects invalid or empty update settings', () {
      expect(
        () => parseDeepLinkSettings(Uri.parse('obtainium://settings/updates')),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/updates?interval=abc'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/updates?interval=-5'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/updates?interval=10'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/updates?interval=50000'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/updates?checkOnStart=1'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
      expect(
        () => parseDeepLinkSettings(
          Uri.parse('obtainium://settings/updates?parallel=yes'),
        ),
        throwsParseError(DeepLinkParseErrorKind.invalidInput),
      );
    });

    test('rejects missing or unknown settings section', () {
      expect(
        () => parseDeepLinkSettings(Uri.parse('obtainium://settings')),
        throwsParseError(DeepLinkParseErrorKind.unknown),
      );
      expect(
        () => parseDeepLinkSettings(Uri.parse('obtainium://settings/other')),
        throwsParseError(DeepLinkParseErrorKind.unknown),
      );
    });
  });

  group('confirmation summaries', () {
    test('summarizes settings changes and exit', () {
      final uri = Uri.parse(
        'obtainium://settings/installer?mode=shizuku&headless=true',
      );
      final req = parseDeepLinkSettings(uri);
      final lines = buildDeepLinkSettingsSummary(uri, req);
      expect(lines.length, 2);
      expect(lines[0].labelKey, 'installMethod');
      expect(lines[0].valueKey, 'installMethodShizuku');
      expect(lines[1].labelKey, 'confirmLinkActionExit');
    });

    test('summarizes update install links', () {
      final uri = Uri.parse(
        'obtainium://update?appId=a.b,c.d&autoInstall=true&silentOnly=true&exit=true',
      );
      final req = parseDeepLinkUpdate(uri);
      final lines = buildDeepLinkUpdateSummary(uri, req);
      expect(lines.length, 3);
      expect(lines[0].labelKey, 'appsString');
      expect(lines[0].valueText, 'a.b, c.d');
      expect(lines[1].labelKey, 'confirmLinkActionSilentOnly');
      expect(lines[2].labelKey, 'confirmLinkActionExit');
    });
  });
}
