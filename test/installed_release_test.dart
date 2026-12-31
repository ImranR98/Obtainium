import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/utils/installed_release.dart';
import 'package:obtainium/utils/min_update_age.dart';

App _app({String latest = '1.2.3+patches.4', List<String> prints = const []}) =>
    App(
      id: 'org.example.app',
      url: 'https://github.com/example/app',
      author: 'example',
      name: 'app',
      installedVersion: '1.2.3',
      latestVersion: latest,
      preferredApkIndex: 0,
      additionalSettings: const {},
      apkFingerprints: prints,
    );

void main() {
  late Directory dir;
  late File apk;
  late String own;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('installed_release');
    apk = File('${dir.path}/base.apk')..writeAsStringSync('an apk');
    own = apkFingerprint(6, '${sha256.convert('an apk'.codeUnits)}');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('recognizes the installed file among the APKs of a release', () async {
    final other = apkFingerprint(6, '0' * 64);
    expect(await matchesApkFingerprint(apk.path, [other, own]), isTrue);
  });

  test('another build of the same size is not the same', () async {
    expect(
      await matchesApkFingerprint(apk.path, [apkFingerprint(6, '0' * 64)]),
      isFalse,
    );
  });

  test('the size has to match as a whole', () async {
    expect(
      await matchesApkFingerprint(apk.path, [
        apkFingerprint(66, own.split(':').last),
      ]),
      isFalse,
    );
  });

  test('a file that is gone or was never hashed is no match', () async {
    expect(await matchesApkFingerprint('${dir.path}/none', [own]), isFalse);
    expect(await matchesApkFingerprint(apk.path, const []), isFalse);
    expect(await isLatestReleaseInstalled(_app(prints: [own]), null), isFalse);
  });

  test('reads the digests GitHub has', () {
    expect(
      apkFingerprintsFromAssets([
        {'name': 'a.apk', 'size': 5, 'digest': 'sha256:ABC'},
        {'name': 'b.apk', 'size': 6, 'digest': null},
        {'name': 'c.apk', 'size': 7, 'digest': 'sha512:def'},
        {'name': 'd.apk', 'size': 8},
      ]),
      {'a.apk': '5:abc'},
    );
  });

  test('is saved with the app, and older files load without it', () {
    final json = _app(prints: ['5:abc']).toJson();
    expect(App.fromJson(json).apkFingerprints, ['5:abc']);
    expect(App.fromJson(json..remove('apkFingerprints')).apkFingerprints, []);
  });

  test('stays with the release while an update is held back', () {
    final held = applyMinAgeSuppression(
      _app(prints: ['5:abc']),
      _app(latest: '2.0', prints: ['6:def']),
    );
    expect(held.apkFingerprints, ['5:abc']);
  });
}
