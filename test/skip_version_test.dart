import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/apps_provider_updates.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

App _app({
  String? installedVersion = '1.0.0',
  String latestVersion = '1.1.0',
  String? skippedVersion,
}) => App(
  id: 'com.example.app',
  url: 'https://example.com/app',
  author: 'Author',
  name: 'App',
  installedVersion: installedVersion,
  latestVersion: latestVersion,
  preferredApkIndex: 0,
  additionalSettings: const {'versionDetection': true},
  skippedVersion: skippedVersion,
);

class _Source extends AppSource {
  @override
  String sourceSpecificStandardizeURL(
    String url, {
    bool forSelection = false,
  }) => url;

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async => const APKDetails(
    '1.1.0',
    [MapEntry('app.apk', 'https://example.com/app.apk')],
    AppNames('Author', 'App'),
    appId: 'com.example.app',
  );
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final settings = SettingsProvider();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings.prefs = await SharedPreferences.getInstance();
  });

  group('isAppUpdateable with a skipped version (#3587)', () {
    test('an update is shown when nothing is skipped', () {
      expect(isAppUpdateable(_app(), settings), isTrue);
    });

    test('the skipped version is not offered as an update', () {
      expect(isAppUpdateable(_app(skippedVersion: '1.1.0'), settings), isFalse);
    });

    test('a newer release is offered again', () {
      expect(
        isAppUpdateable(
          _app(latestVersion: '1.2.0', skippedVersion: '1.1.0'),
          settings,
        ),
        isTrue,
      );
    });
  });

  group('canSkipLatestVersion', () {
    test('an offered update can be skipped', () {
      expect(canSkipLatestVersion(_app(), settings), isTrue);
    });

    test('a skipped version can still be un-skipped', () {
      expect(
        canSkipLatestVersion(_app(skippedVersion: '1.1.0'), settings),
        isTrue,
      );
    });

    test('a hidden downgrade cannot be skipped', () {
      settings.hideDowngrades = true;
      expect(
        canSkipLatestVersion(
          _app(installedVersion: '2.0.0', latestVersion: '1.1.0'),
          settings,
        ),
        isFalse,
      );
    });

    test('an up-to-date app cannot be skipped', () {
      expect(
        canSkipLatestVersion(_app(installedVersion: '1.1.0'), settings),
        isFalse,
      );
    });
  });

  group('recordLatestVersionChange', () {
    test('keeps the skip while the latest version is unchanged', () {
      final current = _app(skippedVersion: '1.1.0');
      expect(
        recordLatestVersionChange(current, current).skippedVersion,
        '1.1.0',
      );
    });

    test('drops the skip when a newer version is found', () {
      final current = _app(skippedVersion: '1.1.0');
      final fetched = current.copyWith(latestVersion: '1.2.0');
      expect(
        recordLatestVersionChange(current, fetched).skippedVersion,
        isNull,
      );
    });
  });

  group('persistence', () {
    test('survives a JSON round trip', () {
      final restored = App.fromJson(_app(skippedVersion: '1.1.0').toJson());
      expect(restored.skippedVersion, '1.1.0');
    });

    test('defaults to null for apps saved before the field existed', () {
      final json = _app().toJson()..remove('skippedVersion');
      expect(App.fromJson(json).skippedVersion, isNull);
    });
  });

  test('an update check keeps the skip of the current app', () async {
    const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathChannel,
      (_) async => Directory.systemTemp.path,
    );
    const deviceChannel = MethodChannel(
      'dev.fluttercommunity.plus/device_info',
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
    addTearDown(() {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathChannel,
        null,
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        deviceChannel,
        null,
      );
    });
    final fetched = await SourceProvider().getApp(
      _Source(),
      'https://example.com/app',
      const {'minimumUpdateAgeDays': '0', 'autoApkFilterByArch': false},
      currentApp: _app(skippedVersion: '1.1.0'),
    );
    expect(fetched.latestVersion, '1.1.0');
    expect(fetched.skippedVersion, '1.1.0');
  });
}
