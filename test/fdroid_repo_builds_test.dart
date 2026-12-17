import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/app_sources/fdroidrepo.dart';

const _repo = 'https://cdn.kde.org/android/stable-releases/fdroid/repo';
const _appId = 'org.kde.itinerary';

Map<String, dynamic> _version(int code, String apk, String abi) => {
  'added': 1792000000000,
  'file': {'name': '/$apk'},
  'manifest': {
    'versionName': '26.08.2',
    'versionCode': code,
    'nativecode': [abi],
  },
};

// Shaped like the KDE repo's index-v2.json: two builds of 26.08.2, each split
// per architecture.
final _index = jsonEncode({
  'packages': {
    _appId: {
      'metadata': {
        'name': {'en-US': 'KDE Itinerary'},
      },
      'versions': {
        'a': _version(
          1792604176,
          'itinerary-20261021-arm64-v8a.apk',
          'arm64-v8a',
        ),
        'b': _version(1792604175, 'itinerary-20261021-x86_64.apk', 'x86_64'),
        'c': _version(
          1792168061,
          'itinerary-20261016-arm64-v8a.apk',
          'arm64-v8a',
        ),
        'd': _version(1792168060, 'itinerary-20261016-x86_64.apk', 'x86_64'),
      },
    },
  },
});

class _TestFDroidRepo extends FDroidRepo {
  final List<String> abis;
  final String repo;
  final String index;

  _TestFDroidRepo(this.abis, {String? repo, String? index})
    : repo = repo ?? _repo,
      index = index ?? _index;

  @override
  Future<List<String>> getSupportedAbis() async => abis;

  @override
  Future<http.Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Map<String, String>? headers,
    Object? postBody,
  }) async {
    if (url != '$repo/index-v2.json') return http.Response('Not found', 404);
    return http.Response(
      index,
      200,
      request: http.Request('GET', Uri.parse(url)),
    );
  }
}

const _multiAbiRepo = 'https://app.simplex.chat/fdroid/repo';
const _multiAbiAppId = 'chat.simplex.app';

Map<String, dynamic> _build(
  int code,
  String versionName,
  String apk,
  List<String>? nativecode,
) => {
  'added': 1792000000000,
  'file': {'name': '/$apk'},
  'manifest': {
    'versionName': versionName,
    'versionCode': code,
    'nativecode': ?nativecode,
  },
};

// Shaped like the SimpleX repo's index-v2.json: each version is published as an
// armeabi-v7a and an arm64-v8a build that share one versionCode, listed 32-bit
// first.
String _multiAbiIndex(Map<String, Map<String, dynamic>> versions) =>
    jsonEncode({
      'packages': {
        _multiAbiAppId: {
          'metadata': {
            'name': {'en-US': 'SimpleX Chat'},
          },
          'versions': versions,
        },
      },
    });

final _simplexIndex = _multiAbiIndex({
  'a': _build(405, '7.1.8', 'chat.simplex.app_armv7_405.apk', ['armeabi-v7a']),
  'b': _build(405, '7.1.8', 'chat.simplex.app_aarch64_405.apk', ['arm64-v8a']),
  'c': _build(403, '7.1.7', 'chat.simplex.app_armv7_403.apk', ['armeabi-v7a']),
  'd': _build(403, '7.1.7', 'chat.simplex.app_aarch64_403.apk', ['arm64-v8a']),
});

Future<List<String>> _multiAbiApkUrls(List<String> abis, String index) async {
  final details = await _TestFDroidRepo(
    abis,
    repo: _multiAbiRepo,
    index: index,
  ).getLatestAPKDetails('$_multiAbiRepo?appId=$_multiAbiAppId', {});
  return details.apkUrls.map((e) => e.value).toList();
}

void main() {
  test('only the newest build of a version name is offered per ABI', () async {
    final details = await _TestFDroidRepo(['arm64-v8a']).getLatestAPKDetails(
      '$_repo?appId=$_appId',
      {'trySelectingSuggestedVersionCode': true},
    );
    expect(details.version, '26.08.2');
    expect(details.apkUrls.map((e) => e.value), [
      '$_repo/itinerary-20261021-arm64-v8a.apk',
    ]);
  });

  test(
    'without a matching ABI, each ABI still gets its newest build',
    () async {
      final details = await _TestFDroidRepo(['armeabi-v7a'])
          .getLatestAPKDetails('$_repo?appId=$_appId', {
            'trySelectingSuggestedVersionCode': true,
          });
      expect(details.apkUrls.map((e) => e.value), [
        '$_repo/itinerary-20261021-arm64-v8a.apk',
        '$_repo/itinerary-20261021-x86_64.apk',
      ]);
    },
  );

  group('device ABI preference order (#3246)', () {
    const arm64Device = ['arm64-v8a', 'armeabi-v7a', 'armeabi'];

    test('an arm64 device is offered only the arm64 build', () async {
      expect(await _multiAbiApkUrls(arm64Device, _simplexIndex), [
        '$_multiAbiRepo/chat.simplex.app_aarch64_405.apk',
      ]);
    });

    test('a 32-bit device is offered only the armeabi-v7a build', () async {
      expect(
        await _multiAbiApkUrls(['armeabi-v7a', 'armeabi'], _simplexIndex),
        ['$_multiAbiRepo/chat.simplex.app_armv7_405.apk'],
      );
    });

    test('the primary ABI build wins over a universal build', () async {
      final index = _multiAbiIndex({
        'a': _build(10, '1.0', 'app-universal.apk', null),
        'b': _build(11, '1.0', 'app-arm64.apk', ['arm64-v8a']),
      });
      expect(await _multiAbiApkUrls(arm64Device, index), [
        '$_multiAbiRepo/app-arm64.apk',
      ]);
    });

    test('a universal build is kept when no ABI-specific build fits', () async {
      final index = _multiAbiIndex({
        'a': _build(10, '1.0', 'app-universal.apk', null),
        'b': _build(11, '1.0', 'app-x86_64.apk', ['x86_64']),
      });
      expect(await _multiAbiApkUrls(arm64Device, index), [
        '$_multiAbiRepo/app-universal.apk',
      ]);
    });

    test('a universal build wins over a secondary ABI build', () async {
      final index = _multiAbiIndex({
        'a': _build(10, '1.0', 'app-universal.apk', null),
        'b': _build(11, '1.0', 'app-armv7.apk', ['armeabi-v7a']),
      });
      expect(await _multiAbiApkUrls(arm64Device, index), [
        '$_multiAbiRepo/app-universal.apk',
      ]);
    });

    test('a secondary ABI build is used when nothing else fits', () async {
      final index = _multiAbiIndex({
        'a': _build(10, '1.0', 'app-armv7.apk', ['armeabi-v7a']),
        'b': _build(11, '1.0', 'app-x86_64.apk', ['x86_64']),
      });
      expect(await _multiAbiApkUrls(arm64Device, index), [
        '$_multiAbiRepo/app-armv7.apk',
      ]);
    });
  });
}
