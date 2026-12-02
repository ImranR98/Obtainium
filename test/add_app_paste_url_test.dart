import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/pages/add_app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _UnusedAppsProvider extends ChangeNotifier implements AppsProvider {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const github = 'https://github.com/example/app';
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  Future<AddAppPageState> pumpPage(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppsProvider>(
            create: (_) => _UnusedAppsProvider(),
          ),
          Provider<NotificationsProvider>(
            create: (_) => NotificationsProvider(),
          ),
          Provider<SourceProvider>.value(value: SourceProvider()),
        ],
        child: const MaterialApp(home: AddAppPage()),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state<AddAppPageState>(find.byType(AddAppPage));
  }

  testWidgets('paste button fills the URL field from the clipboard', (
    tester,
  ) async {
    String? clipboard;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.getData') {
          final text = clipboard;
          return text == null ? null : {'text': text};
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    final state = await pumpPage(tester);
    expect(state.userInput, isEmpty);

    // An empty clipboard leaves the field alone.
    await tester.tap(find.byIcon(Icons.content_paste_rounded));
    await tester.pumpAndSettle();
    expect(state.userInput, isEmpty);

    // A pasted URL lands in the field and resolves to its source.
    clipboard = '  $github  ';
    await tester.tap(find.byIcon(Icons.content_paste_rounded));
    await tester.pumpAndSettle();

    expect(state.userInput, github);
    expect(find.text(github), findsOneWidget);
    expect(state.pickedSource?.sourceIdentifier, 'GitHub');
  });
}
