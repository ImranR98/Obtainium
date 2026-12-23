import 'dart:async';
import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/pages/apps.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records its id when an update check looks up its source. The pending repo
/// rename makes the check stop there, before any network request.
class _RecordingApp extends App {
  const _RecordingApp({
    required super.id,
    required this.checked,
    super.installedVersion = '1.0.0',
    super.categories,
  }) : super(
         url: 'https://github.com/author/$id',
         author: 'Author',
         name: 'App $id',
         latestVersion: '1.0.0',
         preferredApkIndex: 0,
         additionalSettings: const {},
         pendingRepoRenameUrl: 'https://github.com/renamed/$id',
       );

  final List<String> checked;

  @override
  String? get overrideSource {
    checked.add(id);
    return super.overrideSource;
  }
}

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

void main() {
  final checked = <String>[];

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  setUp(checked.clear);

  /// Shows the app list, applies [filter] and refreshes it. Returns the ids of
  /// the apps that were checked.
  Future<List<String>> checkedOnRefresh(
    WidgetTester tester,
    void Function(AppsFilter filter) filter, {
    Set<String> excludedCategories = const {},
  }) async {
    SharedPreferences.setMockInitialValues({
      'tactileFeedbackEnabled': false,
      'checkOnStart': false,
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance()
      ..setCategories({'Work': 0xFF0000FF, 'Games': 0xFF00FF00})
      ..categoriesExcludedFromChecks = excludedCategories;
    final appsProvider = _FakeAppsProvider(settings);
    for (final app in [
      _RecordingApp(id: 'mail', checked: checked, categories: const ['Work']),
      _RecordingApp(
        id: 'chat',
        checked: checked,
        categories: const ['Work', 'Games'],
      ),
      _RecordingApp(id: 'chess', checked: checked, categories: const ['Games']),
      _RecordingApp(id: 'maps', checked: checked, installedVersion: null),
    ]) {
      appsProvider.apps[app.id] = AppInMemory(app, null, null, null);
    }
    final key = GlobalKey<AppsPageState>();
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
        child: MaterialApp(home: AppsPage(key: key)),
      ),
    );
    await tester.pump();
    filter(key.currentState!.filter);
    checked.clear();
    await key.currentState!.refresh();
    final result = List<String>.from(checked);
    await tester.pumpAndSettle();
    return result;
  }

  testWidgets('without a filter, a refresh checks all apps', (tester) async {
    expect(
      await checkedOnRefresh(tester, (_) {}),
      unorderedEquals(['mail', 'chat', 'chess', 'maps']),
    );
  });

  testWidgets('a refresh checks only the apps in the filtered category', (
    tester,
  ) async {
    expect(
      await checkedOnRefresh(tester, (f) => f.categoryFilter = {'Work'}),
      unorderedEquals(['mail', 'chat']),
    );
  });

  testWidgets('a refresh checks only the apps that match the search', (
    tester,
  ) async {
    expect(
      await checkedOnRefresh(tester, (f) => f.nameFilter = 'ch'),
      unorderedEquals(['chat', 'chess']),
    );
  });

  testWidgets('hiding up-to-date apps does not leave them out of a refresh', (
    tester,
  ) async {
    expect(
      await checkedOnRefresh(tester, (f) => f.includeUptodate = false),
      unorderedEquals(['mail', 'chat', 'chess', 'maps']),
    );
    expect(
      await checkedOnRefresh(
        tester,
        (f) => f
          ..includeUptodate = false
          ..categoryFilter = {'Games'},
      ),
      unorderedEquals(['chat', 'chess']),
    );
  });

  testWidgets('categories left out of update checks stay left out', (
    tester,
  ) async {
    expect(
      await checkedOnRefresh(
        tester,
        (f) => f.categoryFilter = {'Work'},
        excludedCategories: {'Games'},
      ),
      ['mail'],
    );
  });

  testWidgets('a filter without matches checks nothing', (tester) async {
    expect(
      await checkedOnRefresh(tester, (f) => f.nameFilter = 'nothing'),
      isEmpty,
    );
  });
}
