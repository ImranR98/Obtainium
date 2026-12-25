import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/github.dart';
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
};

Future<String> _pickLatest(List<String> tagsNewestFirst, String sortMethod) {
  final newest = DateTime(2026, 12, 1);
  final releases = [
    for (final (i, tag) in tagsNewestFirst.indexed)
      _release(tag, newest.subtract(Duration(days: i))),
  ];
  return GitHub()
      .fetchReleaseDetailsWithTagFallback(
        'https://github.com/example/app',
        {
          'fallbackToOlderReleases': true,
          'sortMethodChoice': sortMethod,
          'updateHealthArchived': 'off',
          'minimumUpdateAgeDays': '0',
        },
        (_) async => 'https://api.github.com/repos/example/app/releases',
        null,
        releaseListLoader: (_) async => releases,
      )
      .then((details) => details.version);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => Directory.systemTemp.path,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/device_info'),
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

  for (final sortMethod in ['smartname', 'smartname-datefallback']) {
    for (final tags in [
      ['v1.142.2', 'v1.142.1', 'v1.142.0', 'v1.141.0'],
      ['v1.100.0', 'v1.99.150', 'v1.99.15'],
      ['v2.0-r1236', 'v2.0-r1235', 'v2.0-r1234'],
      ['v8_20241203', 'v8_20241202', 'v8_20241201'],
    ]) {
      test('$sortMethod picks ${tags.first} over ${tags[1]}', () async {
        expect(await _pickLatest(tags, sortMethod), tags.first);
      });
    }
  }
}
