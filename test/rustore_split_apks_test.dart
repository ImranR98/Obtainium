import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:obtainium/app_sources/rustore.dart';
import 'package:obtainium/services/apk_filter_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _universal = ['https://static.rustore.ru/1/universal.apk'];
const _splits = [
  'https://static.rustore.ru/1/base.zip',
  'https://static.rustore.ru/1/config.arm64_v8a.zip',
];

class _RuStore extends RuStore {
  _RuStore({this.universal = _universal, this.splits = _splits});

  final List<String> universal;
  final List<String> splits;

  /// The download requests, by whether they asked for split APKs.
  final askedForSplits = <bool>[];

  @override
  Future<Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Map<String, String>? headers,
    Object? postBody,
  }) async {
    if (postBody is! Map) {
      return Response(
        jsonEncode({
          'body': {'appId': 1, 'appName': 'App', 'versionName': '1.0'},
        }),
        200,
      );
    }
    final wantsSplits = postBody['withoutSplits'] == false;
    if (wantsSplits) {
      expect(postBody['supportedAbis'], ['arm64-v8a', 'armeabi-v7a']);
      expect(postBody['sdkVersion'], 36);
    }
    askedForSplits.add(wantsSplits);
    return Response(
      jsonEncode({
        'downloadUrls': [
          for (final u in wantsSplits ? splits : universal) {'url': u},
        ],
      }),
      200,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
  const deviceInfo = MethodChannel('dev.fluttercommunity.plus/device_info');
  late Directory dir;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('rustore_test');
    messenger.setMockMethodCallHandler(pathProvider, (_) async => dir.path);
    messenger.setMockMethodCallHandler(
      deviceInfo,
      (_) async => {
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
        'version': {
          'codename': 'REL',
          'incremental': '',
          'previewSdkInt': 0,
          'release': '16',
          'sdkInt': 36,
        },
        'supportedAbis': ['arm64-v8a', 'armeabi-v7a'],
        'time': 0,
        'isPhysicalDevice': true,
        'isLowRamDevice': false,
        'freeDiskSize': 0,
        'totalDiskSize': 0,
        'physicalRamSize': 0,
        'availableRamSize': 0,
      },
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(pathProvider, null);
    messenger.setMockMethodCallHandler(deviceInfo, null);
    dir.deleteSync(recursive: true);
  });

  Future<List<String>> urls(_RuStore source, {bool? preferSplits}) async {
    final details = await source.getLatestAPKDetails(
      'https://www.rustore.ru/catalog/app/com.example.app',
      {'preferSplitApks': ?preferSplits},
    );
    return splitMultiApkUrl(details.apkUrls.single.value);
  }

  test('the universal APK is used by default', () async {
    final source = _RuStore();
    expect(await urls(source), _universal);
    expect(await urls(source, preferSplits: false), _universal);
    expect(source.askedForSplits, [false, false]);
  });

  test('split APKs are used if there is no universal APK', () async {
    final source = _RuStore(universal: []);
    expect(await urls(source), _splits);
    expect(source.askedForSplits, [false, true]);
  });

  test('split APKs are used first if they are preferred', () async {
    final source = _RuStore();
    expect(await urls(source, preferSplits: true), _splits);
    expect(source.askedForSplits, [true]);
  });

  test('the universal APK is used if there are no split APKs', () async {
    final source = _RuStore(splits: []);
    expect(await urls(source, preferSplits: true), _universal);
    expect(source.askedForSplits, [true, false]);
  });
}
