import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _release(String tag, DateTime publishedAt) => {
  'tag_name': tag,
  'name': tag,
  'body': '',
  'prerelease': false,
  'draft': false,
  'published_at': publishedAt.toIso8601String(),
  'assets': [
    <String, dynamic>{
      'name': 'app.apk',
      'url': 'https://example.com/$tag/app.apk',
      'browser_download_url': 'https://example.com/$tag/app.apk',
    },
  ],
  'tarball_url': null,
  'zipball_url': null,
  'html_url': 'https://example.com/$tag',
};

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  const deviceChannel = MethodChannel('dev.fluttercommunity.plus/device_info');

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathChannel,
      (_) async => Directory.systemTemp.path,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      deviceChannel,
      (_) async => {
        'version': {
          'codename': 'REL',
          'incremental': '',
          'release': '17',
          'sdkInt': 37,
        },
        for (final key in [
          'board',
          'bootloader',
          'brand',
          'device',
          'display',
          'fingerprint',
          'hardware',
          'host',
          'id',
          'manufacturer',
          'model',
          'product',
          'tags',
          'type',
        ])
          key: '',
        for (final key in [
          'time',
          'freeDiskSize',
          'totalDiskSize',
          'physicalRamSize',
          'availableRamSize',
        ])
          key: 0,
        'isPhysicalDevice': false,
        'isLowRamDevice': false,
      },
    );
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      deviceChannel,
      null,
    );
  });

  group('fetchGitHubReleasePages', () {
    test('combines pages until a short page and keeps per_page', () async {
      final seen = <Uri>[];
      final result = await fetchGitHubReleasePages(
        Uri.parse('https://api.github.com/repos/o/r/releases?per_page=100'),
        (uri) async {
          seen.add(uri);
          final page = int.parse(uri.queryParameters['page']!);
          final count = page == 3 ? 12 : 100;
          return Response(
            jsonEncode(List.generate(count, (i) => {'id': page * 1000 + i})),
            200,
          );
        },
      );

      expect(result.length, 212);
      expect(seen.length, 3);
      expect(seen.first.queryParameters['per_page'], '100');
      expect(seen.map((u) => u.queryParameters['page']).toList(), [
        '1',
        '2',
        '3',
      ]);
    });

    test('stops at maxPages', () async {
      var calls = 0;
      final result = await fetchGitHubReleasePages(
        Uri.parse('https://api.github.com/repos/o/r/releases?per_page=100'),
        (uri) async {
          calls++;
          return Response(jsonEncode(List.generate(100, (i) => i)), 200);
        },
        maxPages: 2,
      );

      expect(calls, 2);
      expect(result.length, 200);
    });

    test('throws on a non-200 page', () async {
      await expectLater(
        fetchGitHubReleasePages(
          Uri.parse('https://api.github.com/repos/o/r/releases?per_page=100'),
          (uri) async => Response('nope', 500),
        ),
        throwsA(isA<ObtainiumError>()),
      );
    });

    test('throws NoReleasesError for a non-list response', () async {
      await expectLater(
        fetchGitHubReleasePages(
          Uri.parse('https://api.github.com/repos/o/r/releases?per_page=100'),
          (uri) async => Response('{}', 200),
        ),
        throwsA(isA<NoReleasesError>()),
      );
    });
  });

  test('finds a stable release past the first page', () async {
    final releases = [
      for (var i = 0; i < 150; i++)
        _release(
          'nightly-$i',
          DateTime(2026, 11, 30).subtract(Duration(days: i)),
        ),
      _release('v1.0.0', DateTime(2026, 1, 1)),
    ];
    Future<Response> request(Uri uri) async {
      final page = int.parse(uri.queryParameters['page'] ?? '1');
      return Response(
        jsonEncode(releases.skip((page - 1) * 100).take(100).toList()),
        200,
      );
    }

    Future<String> requestUrl(bool useTagUrl) async =>
        'https://api.github.com/repos/o/r/'
        '${useTagUrl ? 'tags' : 'releases'}?per_page=100';
    final settings = {
      'fallbackToOlderReleases': true,
      'sortMethodChoice': 'date',
      'filterReleaseTitlesByRegEx': 'nightly',
      'invertReleaseTitlesFilter': true,
      'updateHealthArchived': 'off',
    };

    await expectLater(
      GitHub().fetchReleaseDetailsWithTagFallback(
        'https://github.com/o/r',
        settings,
        requestUrl,
        null,
        releaseListLoader: (url) async {
          final res = await request(Uri.parse(url));
          return jsonDecode(res.body) as List<dynamic>;
        },
      ),
      throwsA(isA<NoReleasesError>()),
    );

    final details = await GitHub().fetchReleaseDetailsWithTagFallback(
      'https://github.com/o/r',
      settings,
      requestUrl,
      null,
      releaseListLoader: (url) =>
          fetchGitHubReleasePages(Uri.parse(url), request),
    );
    expect(details.version, 'v1.0.0');
  });
}
