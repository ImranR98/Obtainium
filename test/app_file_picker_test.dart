import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_detail_widgets.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';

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

  testWidgets('shows per-APK ABIs and universal packages', (tester) async {
    const app = App(
      id: 'com.example.app',
      url: 'https://f-droid.org/packages/com.example.app',
      author: 'Example',
      name: 'Example',
      latestVersion: '1.0.0',
      apkUrls: [
        MapEntry('arm64.apk', 'https://example.com/arm64.apk'),
        MapEntry('universal.apk', 'https://example.com/universal.apk'),
      ],
      preferredApkIndex: 0,
      additionalSettings: {},
    );

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>(
        create: (_) => SettingsProvider(),
        child: const MaterialApp(
          home: Scaffold(
            body: AppFilePicker(
              app: app,
              archs: ['arm64-v8a'],
              apkAbis: {
                'https://example.com/arm64.apk': ['arm64-v8a'],
                'https://example.com/universal.apk': [],
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('ABI: arm64-v8a'), findsOneWidget);
    expect(find.text('Universal'), findsOneWidget);
  });

  testWidgets('on TV, Continue has focus and keeps the recommended APK', (
    tester,
  ) async {
    const app = App(
      id: 'com.example.app',
      url: 'https://f-droid.org/packages/com.example.app',
      author: 'Example',
      name: 'Example',
      latestVersion: '1.0.0',
      apkUrls: [
        MapEntry('armeabi.apk', 'https://example.com/armeabi.apk'),
        MapEntry('arm64.apk', 'https://example.com/arm64.apk'),
      ],
      preferredApkIndex: 0,
      additionalSettings: {},
    );
    const recommended = MapEntry('arm64.apk', 'https://example.com/arm64.apk');
    MapEntry<String, String>? picked;

    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>(
        create: (_) => SettingsProvider()..isTV = true,
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  picked = await showDialog<MapEntry<String, String>?>(
                    context: context,
                    builder: (_) =>
                        const AppFilePicker(app: app, initVal: recommended),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    final continueButton = tester.element(
      find.widgetWithText(FilledButton, 'Continue'),
    );
    final focused = FocusManager.instance.primaryFocus?.context;
    var focusIsOnContinue = false;
    focused?.visitAncestorElements((element) {
      focusIsOnContinue = element == continueButton;
      return !focusIsOnContinue;
    });
    expect(focusIsOnContinue, isTrue);

    // Pressing select (OK on a remote) confirms the recommended APK.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(picked, recommended);
  });
}
