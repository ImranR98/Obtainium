import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAppsProvider extends ChangeNotifier implements AppsProvider {
  _TestAppsProvider(this.settingsProvider, this.cachedAppsDir);

  @override
  Map<String, AppInMemory> apps = {};

  @override
  final SettingsProvider settingsProvider;

  @override
  Directory? cachedAppsDir;

  @override
  Directory get iconsCacheDir => cachedAppsDir!;

  @override
  bool get isBg => true;

  @override
  void notify() => notifyListeners();

  @override
  void scheduleAutoExport() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

App _app(String url, {String? overrideSource}) => App(
  id: 'com.example.app',
  url: url,
  author: 'Author',
  name: 'App',
  installedVersion: null,
  latestVersion: '1.0',
  preferredApkIndex: 0,
  additionalSettings: const {},
  overrideSource: overrideSource,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  late _TestAppsProvider appsProvider;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    dir = Directory.systemTemp.createTempSync('save_apps_source_type_test');
    appsProvider = _TestAppsProvider(settings, dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<String?> save(App app, {bool correctInstallStatus = true}) async {
    await appsProvider.saveApps(
      [app],
      onlyIfExists: false,
      attemptToCorrectInstallStatus: correctInstallStatus,
    );
    return appsProvider.apps[app.id]?.sourceType;
  }

  test('a new app gets its source right away', () async {
    expect(await save(_app('https://github.com/example/app')), 'GitHub');
  });

  test('the source follows a changed URL or source override', () async {
    await save(_app('https://github.com/example/app'));

    expect(await save(_app('https://codeberg.org/example/app')), 'Codeberg');
    expect(
      await save(
        _app('https://git.example.com/example/app', overrideSource: 'GitLab'),
      ),
      'GitLab',
    );
  });

  test('an app without a usable URL can still be saved', () async {
    await save(_app('https://github.com/example/app'));

    expect(
      await save(_app('not a url'), correctInstallStatus: false),
      'GitHub',
    );
    expect(appsProvider.apps['com.example.app']?.app.url, 'not a url');
  });
}
