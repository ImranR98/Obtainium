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

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider, this.apps);

  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> apps;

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

String _name(int i) => 'App ${i.toString().padLeft(2, '0')}';

AppInMemory _app(int i, List<String> categories) => AppInMemory(
  App(
    id: 'com.example.app$i',
    url: 'https://example.com/app$i',
    author: 'Author',
    name: _name(i),
    installedVersion: '1.0',
    latestVersion: '1.0',
    preferredApkIndex: 0,
    additionalSettings: const {},
    categories: categories,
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

  Future<AppsPageState> pumpPage(
    WidgetTester tester, {
    GroupByMode groupBy = GroupByMode.none,
    bool collapseGroupsOnStartup = false,
    List<String> Function(int i)? categoriesOf,
  }) async {
    SharedPreferences.setMockInitialValues({
      'tactileFeedbackEnabled': false,
      'checkOnStart': false,
      'collapseGroupsOnStartup': collapseGroupsOnStartup,
      'groupBy': groupBy.name,
      'categories': jsonEncode({'Games': 0xFF4CAF50, 'Tools': 0xFF2196F3}),
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final apps = [
      for (var i = 0; i < 60; i++) _app(i, categoriesOf?.call(i) ?? []),
    ];
    final key = GlobalKey<AppsPageState>();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppsProvider>.value(
            value: _FakeAppsProvider(settings, {
              for (final a in apps) a.app.id: a,
            }),
          ),
          Provider<NotificationsProvider>.value(
            value: _FakeNotificationsProvider(),
          ),
          Provider<SourceProvider>.value(value: SourceProvider()),
        ],
        child: MaterialApp(home: AppsPage(key: key)),
      ),
    );
    await tester.pumpAndSettle();
    return key.currentState!;
  }

  Future<void> reveal(WidgetTester tester, AppsPageState page, int i) async {
    unawaited(page.revealApp('com.example.app$i'));
    for (var frame = 0; frame < 60; frame++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Finder highlighted() => find.byWidgetPredicate(
    (widget) => widget is AppListTile && widget.detailSelected,
  );

  void expectInView(WidgetTester tester, int i) {
    expect(find.text(_name(i)).hitTestable(), findsWidgets);
    expect(
      find.descendant(of: highlighted(), matching: find.text(_name(i))),
      findsOneWidget,
    );
  }

  testWidgets('scrolls down to an app and highlights it for a while', (
    tester,
  ) async {
    final page = await pumpPage(tester);
    expect(find.text(_name(45)), findsNothing);

    await reveal(tester, page, 45);
    expectInView(tester, 45);

    await tester.pump(const Duration(seconds: 3));
    expect(highlighted(), findsNothing);
    expect(find.text(_name(45)).hitTestable(), findsOneWidget);
  });

  testWidgets('scrolls back up to an app above the current position', (
    tester,
  ) async {
    final page = await pumpPage(tester);
    await reveal(tester, page, 59);
    expect(find.text(_name(3)), findsNothing);

    await reveal(tester, page, 3);
    expectInView(tester, 3);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('expands the first collapsed group that has the app', (
    tester,
  ) async {
    final page = await pumpPage(
      tester,
      groupBy: GroupByMode.category,
      collapseGroupsOnStartup: true,
      categoriesOf: (i) => i == 50 ? ['Games', 'Tools'] : ['Games'],
    );
    expect(find.byType(AppListTile), findsNothing);

    await reveal(tester, page, 50);
    expectInView(tester, 50);
    expect(page.collapsedGroups, {'Tools'});
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('leaves the list alone when a filter hides the app', (
    tester,
  ) async {
    final page = await pumpPage(tester);
    await tester.enterText(find.byType(EditableText), 'App 0');
    await tester.pump(const Duration(milliseconds: 500));
    expect(page.filter.nameFilter, 'App 0');
    expect(page.scrollController.position.maxScrollExtent, greaterThan(0));

    await reveal(tester, page, 45);
    expect(page.scrollController.offset, 0);
    expect(highlighted(), findsNothing);
  });
}
