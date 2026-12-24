import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apk_info_bridge.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _apkInfoChannel = MethodChannel('dev.imranr.obtainium/apk_info');
const _packageManagerChannel = MethodChannel('android_package_manager');
final _pngBytes = Uint8List.fromList([137, 80, 78, 71, 1, 2, 3]);

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider, this.dir);

  final Directory dir;

  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> apps = {};

  @override
  Directory? cachedAppsDir;

  @override
  Directory get iconsCacheDir => dir;

  @override
  bool get isBg => false;

  @override
  void scheduleAutoExport() {}

  @override
  void notify() => notifyListeners();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

App _app({String name = 'com.example.app'}) => App(
  id: 'com.example.app',
  url: 'https://example.com/app',
  author: 'Author',
  name: name,
  latestVersion: '1.0',
  preferredApkIndex: 0,
  additionalSettings: const {},
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _apkInfoChannel,
      null,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      _packageManagerChannel,
      null,
    );
  });

  group('ApkInfoBridge', () {
    test('reads the package name, label and icon of an APK', () async {
      MethodCall? received;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(_apkInfoChannel, (
        call,
      ) async {
        received = call;
        return {
          'packageName': 'com.example.app',
          'label': 'Example App',
          'icon': _pngBytes,
        };
      });
      final info = await ApkInfoBridge.instance.readLabelAndIcon('/x/a.apk');
      expect(received!.method, 'readLabelAndIcon');
      expect(received!.arguments, {'path': '/x/a.apk'});
      expect(info.packageName, 'com.example.app');
      expect(info.label, 'Example App');
      expect(info.icon, _pngBytes);
    });

    test('a platform failure is a named error', () async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _apkInfoChannel,
        (call) async =>
            throw PlatformException(code: 'APK_INFO_FAILED', message: 'bad'),
      );
      expect(
        ApkInfoBridge.instance.readLabelAndIcon('/x/a.apk'),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.toString(),
            'message',
            contains('APK_INFO_FAILED'),
          ),
        ),
      );
    });

    test('an incomplete answer is an error, not a partial result', () async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _apkInfoChannel,
        (call) async => {'packageName': 'com.example.app', 'label': 'X'},
      );
      expect(
        ApkInfoBridge.instance.readLabelAndIcon('/x/a.apk'),
        throwsA(isA<ObtainiumError>()),
      );
    });

    test('a missing native side is an error', () async {
      expect(
        ApkInfoBridge.instance.readLabelAndIcon('/x/a.apk'),
        throwsA(isA<ObtainiumError>()),
      );
    });
  });

  group('cached names and icons of apps that are not installed', () {
    late Directory dir;
    late SettingsProvider settings;
    late _FakeAppsProvider provider;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = SettingsProvider()
        ..prefs = await SharedPreferences.getInstance();
      dir = Directory.systemTemp.createTempSync('obtainium_keep_icon');
      provider = _FakeAppsProvider(settings, dir)
        ..cachedAppsDir = dir
        ..apps = {'com.example.app': AppInMemory(_app(), null, null, null)};
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        _packageManagerChannel,
        (_) async => null,
      );
    });

    tearDown(() => dir.deleteSync(recursive: true));

    File iconFile() => File('${dir.path}/com.example.app.png');

    test('the setting is off by default', () {
      expect(settings.keepApkNameAndIcon, isFalse);
    });

    test(
      'saving a not-installed app drops its cached icon by default',
      () async {
        iconFile().writeAsBytesSync(_pngBytes);
        await provider.saveApps([_app()]);
        expect(iconFile().existsSync(), isFalse);
      },
    );

    test('with the setting on, the cached icon is kept', () async {
      settings.keepApkNameAndIcon = true;
      iconFile().writeAsBytesSync(_pngBytes);
      await provider.saveApps([_app()]);
      expect(iconFile().existsSync(), isTrue);
    });

    test('an APK label and icon are stored for a not-installed app', () async {
      settings.keepApkNameAndIcon = true;
      await provider.rememberApkLabelAndIcon(
        'com.example.app',
        ApkLabelAndIcon(
          packageName: 'com.example.app',
          label: 'Example App',
          icon: _pngBytes,
        ),
      );
      expect(provider.apps['com.example.app']!.app.name, 'Example App');
      expect(provider.apps['com.example.app']!.icon, _pngBytes);
      expect(iconFile().readAsBytesSync(), _pngBytes);
    });

    test('an APK of another package is ignored', () async {
      settings.keepApkNameAndIcon = true;
      await provider.rememberApkLabelAndIcon(
        'com.example.app',
        ApkLabelAndIcon(
          packageName: 'com.other.app',
          label: 'Other',
          icon: _pngBytes,
        ),
      );
      expect(provider.apps['com.example.app']!.app.name, 'com.example.app');
      expect(provider.apps['com.example.app']!.icon, isNull);
      expect(iconFile().existsSync(), isFalse);
    });

    test('an unknown app is ignored', () async {
      settings.keepApkNameAndIcon = true;
      await provider.rememberApkLabelAndIcon(
        'com.unknown.app',
        ApkLabelAndIcon(
          packageName: 'com.unknown.app',
          label: 'Unknown',
          icon: _pngBytes,
        ),
      );
      expect(File('${dir.path}/com.unknown.app.png').existsSync(), isFalse);
    });
  });
}
