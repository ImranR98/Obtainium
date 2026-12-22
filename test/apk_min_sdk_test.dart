import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/utils/apk_min_sdk.dart';

import 'support/apk_fixtures.dart';

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('apk_min_sdk_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  String writeFile(String name, List<int> bytes) =>
      (File('${dir.path}/$name')..writeAsBytesSync(bytes)).path;

  test('reports an APK that needs a newer Android version', () async {
    final apk = writeFile('app.apk', buildApk(minSdkVersion: 36));

    final error = await findAndroidTooOldError([apk], 31);

    expect(error?.code, 'ANDROID_TOO_OLD');
    expect(error?.data, {'requiredSdk': 36, 'deviceSdk': 31});
  });

  test('does not blame the Android version when it is new enough', () async {
    final apk = writeFile('app.apk', buildApk(minSdkVersion: 31));

    expect(await findAndroidTooOldError([apk], 31), isNull);
  });

  test('uses the lowest version when there are several APKs', () async {
    final newest = writeFile('a.apk', buildApk(minSdkVersion: 36));
    final older = writeFile('b.apk', buildApk(minSdkVersion: 33));
    final split = writeFile('split.apk', buildApk());

    final error = await findAndroidTooOldError([newest, older, split], 31);

    expect(error?.data['requiredSdk'], 33);
    expect(await findAndroidTooOldError([newest, older, split], 33), isNull);
  });

  test('ignores files that are not readable APKs', () async {
    final broken = writeFile('broken.apk', [1, 2, 3]);
    final noManifest = writeFile(
      'other.apk',
      buildZip(const [
        FixtureFile('a.txt', [1]),
      ]),
    );

    expect(
      await findAndroidTooOldError([
        broken,
        noManifest,
        '${dir.path}/missing.apk',
      ], 31),
      isNull,
    );
  });
}
