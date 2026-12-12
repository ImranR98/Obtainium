import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/pages/update_health.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider, List<App> apps) {
    for (final app in apps) {
      this.apps[app.id] = AppInMemory(app, null, null, null);
    }
  }

  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> apps = {};

  @override
  Directory get iconsCacheDir =>
      Directory('${Directory.systemTemp.path}/obtainium_update_health_icons');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

App _app(
  String id,
  String name, {
  String? installedVersion,
  bool updateHealthEnabled = true,
}) => App(
  id: id,
  url: 'https://example.com/$id',
  author: 'Author',
  name: name,
  installedVersion: installedVersion,
  latestVersion: '1.0.0',
  preferredApkIndex: 0,
  additionalSettings: const {},
  isArchived: true,
  updateHealthEnabled: updateHealthEnabled,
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

  Future<SettingsProvider> pumpPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final appsProvider = _FakeAppsProvider(settings, [
      _app('com.example.installed', 'Installed App', installedVersion: '1.0.0'),
      _app('com.example.missing', 'Missing App'),
      _app(
        'com.example.ignored',
        'Ignored Missing App',
        updateHealthEnabled: false,
      ),
    ]);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppsProvider>.value(value: appsProvider),
        ],
        child: const MaterialApp(home: UpdateHealthPage()),
      ),
    );
    await tester.pumpAndSettle();
    return settings;
  }

  testWidgets('non-installed apps are listed by default', (tester) async {
    await pumpPage(tester);
    expect(find.text('Installed App'), findsOneWidget);
    expect(find.text('Missing App'), findsOneWidget);
    expect(find.text('Ignored Missing App'), findsOneWidget);
  });

  testWidgets('the toggle hides non-installed apps and persists', (
    tester,
  ) async {
    final settings = await pumpPage(tester);
    final toggle = find.descendant(
      of: find.widgetWithText(
        ToggleTile,
        translations['updateHealthHideNonInstalled'] as String,
      ),
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(toggle);
    await tester.pumpAndSettle();
    await tester.tap(toggle);
    await tester.pumpAndSettle();

    expect(settings.updateHealthHideNonInstalled, isTrue);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'updateHealthHideNonInstalled',
      ),
      isTrue,
    );
    expect(find.text('Installed App'), findsOneWidget);
    expect(find.text('Missing App'), findsNothing);
    expect(find.text('Ignored Missing App'), findsNothing);
    expect(
      find.text(translations['updateHealthIgnoredApps'] as String),
      findsNothing,
    );
  });
}
