import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:obtainium/app_sources/sidequest.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/source_provider.dart';

class _FakeSideQuest extends SideQuest {
  final Future<Response> Function(String url) handler;
  final requests = <String>[];

  _FakeSideQuest(this.handler);

  @override
  Future<Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Map<String, String>? headers,
    Object? postBody,
  }) {
    requests.add(url);
    return handler(url);
  }
}

Response _appResponse({
  int appsId = 12345,
  String name = 'Example VR App',
  String userName = 'Example Dev',
  String? packageName = 'com.example.vrapp',
  String? versionName = '1.4.8',
  dynamic versionCode = 43,
  String? updated = '1700000000000',
  List<Map<String, dynamic>>? urls,
}) => Response(
  jsonEncode({
    'apps_id': appsId,
    'name': name,
    'user_name': userName,
    'packagename': packageName,
    'versionname': versionName,
    'versioncode': versionCode,
    'updated': updated,
    'urls':
        urls ??
        [
          {
            'link_url': 'https://discord.gg/example',
            'provider': 'Discord',
            'extn': 'gg/example',
          },
          {
            'link_url': 'https://cdn.sidequestvr.com/file/1001/example-148.apk',
            'provider': 'APK',
            'extn': 'apk',
          },
        ],
  }),
  200,
);

void main() {
  group('URL standardization and source detection', () {
    test('standardizes sidequestvr.com and sdq.st URLs', () {
      final source = SideQuest();
      expect(
        source.standardizeUrl('https://sidequestvr.com/app/12345'),
        'https://sidequestvr.com/app/12345',
      );
      expect(
        source.standardizeUrl(
          'https://www.sidequestvr.com/app/12345/example-vr-app?ref=1',
        ),
        'https://sidequestvr.com/app/12345',
      );
      expect(
        source.standardizeUrl(
          'https://sidequestvr.com/#/app/12345/example-vr-app',
        ),
        'https://sidequestvr.com/app/12345',
      );
      expect(
        source.standardizeUrl('https://sdq.st/a/12345'),
        'https://sidequestvr.com/app/12345',
      );
    });

    test('rejects invalid SideQuest URLs', () {
      final source = SideQuest();
      expect(
        () => source.standardizeUrl('https://sidequestvr.com/apps'),
        throwsA(isA<InvalidURLError>()),
      );
      expect(
        () => source.standardizeUrl('https://sdq.st/go'),
        throwsA(isA<InvalidURLError>()),
      );
    });

    test('SourceProvider auto-detects SideQuest for both domains', () {
      final sp = SourceProvider();
      expect(
        sp.getSource('https://sidequestvr.com/app/12345/example-vr-app'),
        isA<SideQuest>(),
      );
      expect(sp.getSource('https://sdq.st/a/12345'), isA<SideQuest>());
    });
  });

  group('getLatestAPKDetails', () {
    test('parses metadata, APK URLs, releaseDate, and package ID', () async {
      final source = _FakeSideQuest((url) async => _appResponse());
      final details = await source.getLatestAPKDetails(
        'https://sidequestvr.com/app/12345',
        const {},
      );
      expect(source.requests, ['https://api.sidequestvr.com/v2/apps/12345']);
      expect(details.version, '1.4.8');
      expect(details.appId, 'com.example.vrapp');
      expect(details.names.name, 'Example VR App');
      expect(details.names.author, 'Example Dev');
      expect(
        details.apkUrls.single.value,
        'https://cdn.sidequestvr.com/file/1001/example-148.apk',
      );
      expect(
        details.releaseDate,
        DateTime.fromMillisecondsSinceEpoch(1700000000000, isUtc: true),
      );
    });

    test('extracts platform-keyed JSON link_url and prioritizes Quest', () async {
      final source = _FakeSideQuest(
        (url) async => _appResponse(
          urls: [
            {
              'link_url':
                  '{"6":"https://cdn.sidequestvr.com/file/1002/example-pico.apk"}',
              'provider': 'APK',
              'extn': 'apk',
            },
            {
              'link_url':
                  '{"1":"https://cdn.sidequestvr.com/file/1003/example-quest.apk"}',
              'provider': 'APK',
              'extn': 'apk',
            },
          ],
        ),
      );
      final details = await source.getLatestAPKDetails(
        'https://sidequestvr.com/app/12345',
        const {},
      );
      expect(details.apkUrls.map((e) => e.value).toList(), [
        'https://cdn.sidequestvr.com/file/1003/example-quest.apk',
        'https://cdn.sidequestvr.com/file/1002/example-pico.apk',
      ]);
    });

    test('extracts GitHub Release APK and ignores repo/social links', () async {
      final source = _FakeSideQuest(
        (url) async => _appResponse(
          appsId: 67890,
          name: 'Another Example App',
          userName: 'Another Dev',
          packageName: 'com.example.another',
          versionName: '0.1.0',
          versionCode: 100,
          urls: [
            {
              'link_url':
                  'https://github.com/example-dev/example-app/releases/download/0.1.0/example.apk',
              'provider': 'Github Release',
              'extn': 'apk',
            },
            {
              'link_url': 'https://github.com/example-dev/example-app',
              'provider': 'Github',
              'extn': 'com/example-dev/example-app',
            },
          ],
        ),
      );
      final details = await source.getLatestAPKDetails(
        'https://sidequestvr.com/app/67890',
        const {},
      );
      expect(
        details.apkUrls.single.value,
        'https://github.com/example-dev/example-app/releases/download/0.1.0/example.apk',
      );
    });

    test('uses versioncode when version-code matching is enabled', () async {
      final source = _FakeSideQuest((url) async => _appResponse());
      final details = await source.getLatestAPKDetails(
        'https://sidequestvr.com/app/12345',
        const {'useVersionCodeAsOSVersion': true},
      );
      expect(details.version, '43');
    });

    test('ignores com.autogen.* placeholder package names', () async {
      final source = _FakeSideQuest(
        (url) async => _appResponse(packageName: 'com.autogen.1000000000000'),
      );
      final details = await source.getLatestAPKDetails(
        'https://sidequestvr.com/app/12345',
        const {},
      );
      expect(details.appId, isNull);
      expect(
        await source.tryInferringAppId('https://sidequestvr.com/app/12345'),
        isNull,
      );
    });

    test('throws NoAPKError when listing has only Meta store links', () async {
      final source = _FakeSideQuest(
        (url) async => _appResponse(
          urls: [
            {
              'link_url':
                  'https://www.meta.com/experiences/example-app/9999999999999999/',
              'provider': 'Oculus Quest',
              'extn': 'com/experiences/example-app/9999999999999999/',
            },
          ],
        ),
      );
      await expectLater(
        source.getLatestAPKDetails(
          'https://sidequestvr.com/app/12345',
          const {},
        ),
        throwsA(isA<NoAPKError>()),
      );
    });

    test(
      'throws NoVersionError when versionname and versioncode are absent',
      () async {
        final source = _FakeSideQuest(
          (url) async => _appResponse(versionName: '', versionCode: null),
        );
        await expectLater(
          source.getLatestAPKDetails(
            'https://sidequestvr.com/app/12345',
            const {},
          ),
          throwsA(isA<NoVersionError>()),
        );
      },
    );

    test('throws NoReleasesError when response has no apps_id', () async {
      final source = _FakeSideQuest(
        (url) async => Response(jsonEncode({}), 200),
      );
      await expectLater(
        source.getLatestAPKDetails(
          'https://sidequestvr.com/app/12345',
          const {},
        ),
        throwsA(isA<NoReleasesError>()),
      );
    });
  });

  group('search', () {
    test('queries sideloadable apps and returns canonical URLs', () async {
      final source = _FakeSideQuest(
        (url) async => Response(
          jsonEncode([
            {
              'apps_id': 101,
              'name': 'Example VR One',
              'summary': 'First example VR app',
            },
            {
              'apps_id': 202,
              'name': 'Example VR Two',
              'summary': 'Second example VR app',
            },
          ]),
          200,
        ),
      );
      final results = await source.search('example');
      expect(
        source.requests.single,
        'https://api.sidequestvr.com/v2/apps?search=example&app_download_method=3&limit=25',
      );
      expect(results, {
        'https://sidequestvr.com/app/101': [
          'Example VR One',
          'First example VR app',
        ],
        'https://sidequestvr.com/app/202': [
          'Example VR Two',
          'Second example VR app',
        ],
      });
    });
  });
}
