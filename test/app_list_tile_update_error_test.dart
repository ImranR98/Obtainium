import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/src/localization.dart';
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/main.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _downgradeError =
    'Cannot install an older version of an app (versionCode 118502 -> 18702)';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.app, this.settingsProvider);

  final AppInMemory app;
  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> get apps => {app.app.id: app};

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

  Future<void> updateThenFail(
    WidgetTester tester, {
    bool scrollAway = false,
  }) async {
    SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final app = AppInMemory(
      const App(
        id: 'app.aves.libre',
        url: 'https://github.com/deckerst/aves',
        author: 'deckerst',
        name: 'Aves Libre',
        installedVersion: '1.15.11',
        latestVersion: '1.15.13',
        apkUrls: [
          MapEntry(
            'app-libre-arm64-v8a-release.apk',
            'https://example.com/app-libre-arm64-v8a-release.apk',
          ),
        ],
        preferredApkIndex: 0,
        additionalSettings: {},
      ),
      null,
      null,
      null,
    );
    final appsProvider = _FakeAppsProvider(app, settings);
    final scroll = ScrollController();
    addTearDown(scroll.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          Provider<NotificationsProvider>(
            create: (_) => NotificationsProvider(),
          ),
        ],
        child: MaterialApp(
          navigatorKey: appNavigatorKey,
          home: Scaffold(
            body: ListView.builder(
              controller: scroll,
              itemCount: 200,
              addAutomaticKeepAlives: false,
              itemBuilder: (_, i) => i == 0
                  ? AppListTile(
                      appInMemory: app,
                      settingsProvider: settings,
                      appsProvider: appsProvider,
                      multiSelected: false,
                      detailSelected: false,
                      autofocus: false,
                      onTap: () {},
                      onToggleSelected: () {},
                    )
                  : const SizedBox(height: 80),
            ),
          ),
        ),
      ),
    );

    final failure = Completer<void>();
    const deviceChannel = MethodChannel(
      'dev.fluttercommunity.plus/device_info',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      deviceChannel,
      (_) async {
        await failure.future;
        throw PlatformException(code: 'INSTALL', message: _downgradeError);
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        deviceChannel,
        null,
      ),
    );

    await tester.tap(find.byTooltip('Update'));
    app.downloadProgress = 50;
    await tester.pump();
    expect(find.byTooltip('Update'), findsNothing);

    if (scrollAway) {
      scroll.jumpTo(5000);
      await tester.pump();
      expect(find.byType(AppListTile), findsNothing);
    }

    app.downloadProgress = null;
    failure.complete();
    await tester.pumpAndSettle();

    expect(find.textContaining(_downgradeError), findsOneWidget);
  }

  testWidgets(
    'an install error after tapping the list update button is shown (#3569)',
    (tester) => updateThenFail(tester),
  );

  testWidgets(
    'the install error is shown even if the tile was scrolled away (#3569)',
    (tester) => updateThenFail(tester, scrollAway: true),
  );
}
