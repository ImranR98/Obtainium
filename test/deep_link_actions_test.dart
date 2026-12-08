import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/utils/deep_link_actions.dart';

void main() {
  DeepLinkChange? change(String link) => deepLinkChange(Uri.parse(link));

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
}
