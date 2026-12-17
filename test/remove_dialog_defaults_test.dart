import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider);

  @override
  final SettingsProvider settingsProvider;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _installedApp = App(
  id: 'com.example.app',
  url: 'https://example.com/app',
  author: 'Author',
  name: 'App',
  installedVersion: '1.0',
  latestVersion: '1.0',
  preferredApkIndex: 0,
  additionalSettings: {},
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

  Future<List<bool>> openDialogSwitches(
    WidgetTester tester,
    Map<String, Object> prefs,
  ) async {
    SharedPreferences.setMockInitialValues({
      'tactileFeedbackEnabled': false,
      ...prefs,
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final appsProvider = _FakeAppsProvider(settings);
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () =>
                  appsProvider.removeAppsWithModal(context, [_installedApp]),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Remove from Obtainium'), findsOneWidget);
    expect(find.text('Uninstall from device'), findsOneWidget);
    return tester
        .widgetList<Switch>(find.byType(Switch))
        .map((s) => s.value)
        .toList();
  }

  testWidgets('the dialog keeps its usual defaults', (tester) async {
    expect(await openDialogSwitches(tester, const {}), [true, false]);
  });

  testWidgets('the dialog starts from the configured defaults', (tester) async {
    expect(
      await openDialogSwitches(tester, const {
        'removeDialogRemoveEntryDefault': false,
        'removeDialogUninstallDefault': true,
      }),
      [false, true],
    );
  });

  test('the settings default to removing the entry only', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    expect(settings.removeDialogRemoveEntryDefault, isTrue);
    expect(settings.removeDialogUninstallDefault, isFalse);
    settings.removeDialogRemoveEntryDefault = false;
    settings.removeDialogUninstallDefault = true;
    expect(settings.removeDialogRemoveEntryDefault, isFalse);
    expect(settings.removeDialogUninstallDefault, isTrue);
  });
}
