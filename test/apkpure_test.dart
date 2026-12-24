import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/apkpure.dart';

void main() {
  final source = APKPure();

  Map<String, dynamic> variant(String architecture, String versionCode) => {
    'package_name': 'com.example.app',
    'version_code': versionCode,
    'version_name': '1.0',
    'native_code': [architecture],
    'asset': {'type': 'APK', 'url': 'https://example.com/$versionCode.apk'},
    'title': 'Example',
    'developer': 'Example',
  };

  test(
    'chooses highest-priority supported ABI when APKPure lists 32-bit first',
    () async {
      final details = await source.getDetailsForVersion(
        [variant('armeabi-v7a', '1'), variant('arm64-v8a', '2')],
        ['arm64-v8a', 'armeabi-v7a'],
        {'autoApkFilterByArch': true, 'useFirstApkOfVersion': true},
      );

      expect(details.apkUrls.map((apk) => apk.key), [
        'com.example.app-2-arm64-v8a.apk',
      ]);
    },
  );

  test('preserves API order when architecture filtering is disabled', () async {
    final details = await source.getDetailsForVersion(
      [variant('armeabi-v7a', '1'), variant('arm64-v8a', '2')],
      ['arm64-v8a', 'armeabi-v7a'],
      {'autoApkFilterByArch': false, 'useFirstApkOfVersion': true},
    );

    expect(details.apkUrls.single.key, 'com.example.app-1-armeabi-v7a.apk');
  });

  test(
    'keeps universal variants before architecture-specific variants',
    () async {
      final details = await source.getDetailsForVersion(
        [variant('arm64-v8a', '2'), variant('universal', '1')],
        ['arm64-v8a', 'armeabi-v7a'],
        {'autoApkFilterByArch': true, 'useFirstApkOfVersion': false},
      );

      expect(details.apkUrls.map((apk) => apk.key), [
        'com.example.app-1-universal.apk',
        'com.example.app-2-arm64-v8a.apk',
      ]);
    },
  );

  test('keeps sole supported architecture unchanged', () async {
    final details = await source.getDetailsForVersion(
      [variant('arm64-v8a', '2')],
      ['arm64-v8a', 'armeabi-v7a'],
      {'autoApkFilterByArch': true, 'useFirstApkOfVersion': true},
    );

    expect(details.apkUrls.single.key, 'com.example.app-2-arm64-v8a.apk');
  });
}
