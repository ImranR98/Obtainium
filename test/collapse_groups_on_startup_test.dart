import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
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
  _FakeAppsProvider(this.settingsProvider);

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
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeNotificationsProvider implements NotificationsProvider {
  @override
  Future<void> cancel(int id) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppInMemory _app(String id, String name, String category) => AppInMemory(
  App(
    id: id,
    url: 'https://example.com/$id',
    author: 'Author',
    name: name,
    installedVersion: '1.0',
    latestVersion: '1.0',
    preferredApkIndex: 0,
    additionalSettings: const {},
    categories: [category],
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

  Future<void> pumpPageThenLoadApps(
    WidgetTester tester, {
    required bool collapseGroupsOnStartup,
  }) async {
    SharedPreferences.setMockInitialValues({
      'tactileFeedbackEnabled': false,
      'checkOnStart': false,
      'collapseGroupsOnStartup': collapseGroupsOnStartup,
      'groupBy': GroupByMode.category.name,
      'categories': jsonEncode({'Games': 0xFF4CAF50, 'Tools': 0xFF2196F3}),
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final appsProvider = _FakeAppsProvider(settings);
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
        child: const MaterialApp(home: AppsPage()),
      ),
    );
    await tester.pump();

    appsProvider.loadingApps = true;
    appsProvider.notify();
    await tester.pump();

    appsProvider.apps = {
      'com.example.game': _app('com.example.game', 'Some Game', 'Games'),
      'com.example.tool': _app('com.example.tool', 'Some Tool', 'Tools'),
    };
    appsProvider.loadingApps = false;
    appsProvider.notify();
    await tester.pumpAndSettle();
  }

  testWidgets(
    'groups are collapsed on startup when the apps finish loading after the '
    'first frame',
    (tester) async {
      await pumpPageThenLoadApps(tester, collapseGroupsOnStartup: true);
      expect(find.text('Games'), findsWidgets);
      expect(find.text('Tools'), findsWidgets);
      expect(find.text('Some Game'), findsNothing);
      expect(find.text('Some Tool'), findsNothing);
    },
  );

  testWidgets('groups stay expanded when the setting is off', (tester) async {
    await pumpPageThenLoadApps(tester, collapseGroupsOnStartup: false);
    expect(find.text('Some Game'), findsOneWidget);
    expect(find.text('Some Tool'), findsOneWidget);
  });
}
