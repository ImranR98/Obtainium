import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  @override
  Map<String, AppInMemory> get apps => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  Future<void> pumpTile(
    WidgetTester tester, {
    String installedVersion = '1.0.0',
    String latestVersion = '1.1.0',
    String? skippedVersion = '1.1.0',
    bool disabled = false,
    bool hideDowngrades = false,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    settings.hideDowngrades = hideDowngrades;
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          home: Scaffold(
            body: AppListTile(
              appInMemory: AppInMemory(
                App(
                  id: 'com.example.app',
                  url: 'https://example.com/app',
                  author: 'Author',
                  name: 'App',
                  installedVersion: installedVersion,
                  latestVersion: latestVersion,
                  preferredApkIndex: 0,
                  additionalSettings: const {'versionDetection': true},
                  skippedVersion: skippedVersion,
                  disabled: disabled,
                ),
                null,
                null,
                null,
              ),
              settingsProvider: settings,
              appsProvider: _FakeAppsProvider(),
              multiSelected: false,
              detailSelected: false,
              autofocus: false,
              onTap: () {},
              onToggleSelected: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  final mark = find.byIcon(Icons.skip_next_rounded);

  testWidgets('an app with a skipped version is marked', (tester) async {
    await pumpTile(tester);
    expect(mark, findsOneWidget);
    expect(find.byTooltip('1.1.0 Latest (skipped)'), findsOneWidget);
  });

  testWidgets('an app with nothing skipped is not marked', (tester) async {
    await pumpTile(tester, skippedVersion: null);
    expect(mark, findsNothing);
  });

  testWidgets('the mark goes away with a newer version', (tester) async {
    await pumpTile(tester, latestVersion: '1.2.0');
    expect(mark, findsNothing);
  });

  testWidgets('the mark goes away once the skipped version is installed', (
    tester,
  ) async {
    await pumpTile(tester, installedVersion: '1.1.0');
    expect(mark, findsNothing);
  });

  testWidgets('a hidden downgrade is not marked', (tester) async {
    await pumpTile(tester, installedVersion: '1.2.0', hideDowngrades: true);
    expect(mark, findsNothing);
  });

  testWidgets('a disabled app is not marked', (tester) async {
    await pumpTile(tester, disabled: true);
    expect(mark, findsNothing);
  });
}
