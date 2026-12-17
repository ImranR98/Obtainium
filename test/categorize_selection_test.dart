import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/pages/apps.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider, this.dir);

  final Directory dir;
  int autoExports = 0;

  @override
  Directory? cachedAppsDir;

  @override
  Directory get iconsCacheDir => dir;

  @override
  void scheduleAutoExport() => autoExports++;

  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> apps = {};

  @override
  bool loadingApps = false;

  @override
  Future<void> waitForAppsToLoad() async {}

  @override
  Completer<List<App>>? updateCheckCompleter;

  @override
  CancellationToken? updateCheckCancellation;

  @override
  final ValueNotifier<double?> refreshProgress = ValueNotifier<double?>(null);

  @override
  void notify() => notifyListeners();

  @override
  Iterable<AppInMemory> getAppValues() => apps.values;

  @override
  bool get isBg => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationsProvider implements NotificationsProvider {
  @override
  Future<void> cancel(int id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppInMemory _app(String id, String name) => AppInMemory(
  App(
    id: id,
    url: 'https://example.com/$id',
    author: 'Author',
    name: name,
    installedVersion: '1.0',
    latestVersion: '1.0',
    preferredApkIndex: 0,
    additionalSettings: const {},
    categories: const ['Games'],
  ),
  null,
  null,
  null,
);

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  Future<
    ({
      _FakeAppsProvider appsProvider,
      GlobalKey<AppsPageState> pageKey,
      bool? Function() hasSelection,
    })
  >
  pumpWithSelectedApp(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({
      'tactileFeedbackEnabled': false,
      'checkOnStart': false,
      'categories': jsonEncode({'Games': 0xFF4CAF50, 'Tools': 0xFF2196F3}),
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final dir = Directory.systemTemp.createTempSync('obtainium_categorize');
    addTearDown(() => dir.deleteSync(recursive: true));
    const packageManager = MethodChannel('android_package_manager');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      packageManager,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        packageManager,
        null,
      ),
    );
    final appsProvider = _FakeAppsProvider(settings, dir)
      ..cachedAppsDir = dir
      ..apps = {'com.example.game': _app('com.example.game', 'Some Game')};
    final pageKey = GlobalKey<AppsPageState>();
    bool? hasSelection;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppsProvider>.value(value: appsProvider),
          Provider<NotificationsProvider>.value(
            value: _FakeNotificationsProvider(),
          ),
          Provider<SourceProvider>.value(value: SourceProvider()),
        ],
        child: MaterialApp(
          home: AppsPage(
            key: pageKey,
            onSelectionChanged: (value) => hasSelection = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Some Game'));
    await tester.pumpAndSettle();
    expect(hasSelection, isTrue);
    expect(pageKey.currentState!.selectedAppIds, {'com.example.game'});

    pageKey.currentState!.showSelectedAppActions();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Categorize'));
    await tester.pumpAndSettle();
    return (
      appsProvider: appsProvider,
      pageKey: pageKey,
      hasSelection: () => hasSelection,
    );
  }

  testWidgets('moving selected apps to another category clears the selection', (
    tester,
  ) async {
    final page = await pumpWithSelectedApp(tester);
    await tester.tap(find.text('Tools'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 40 && page.appsProvider.autoExports == 0; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    expect(page.appsProvider.autoExports, 1);

    expect(
      page.appsProvider.apps['com.example.game']!.app.categories,
      contains('Tools'),
    );
    expect(page.pageKey.currentState!.selectedAppIds, isEmpty);
    expect(page.hasSelection(), isFalse);
  });

  testWidgets('closing the dialog without a change keeps the selection', (
    tester,
  ) async {
    final page = await pumpWithSelectedApp(tester);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(page.appsProvider.autoExports, 0);
    expect(page.pageKey.currentState!.selectedAppIds, {'com.example.game'});
    expect(page.hasSelection(), isTrue);
  });
}
