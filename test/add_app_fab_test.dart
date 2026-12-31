import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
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
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;
  final addFab = find.widgetWithIcon(FloatingActionButton, Icons.add_rounded);
  final inlineAdd = find.widgetWithIcon(IconButton, Icons.add_rounded);

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  Future<void> pumpPage(WidgetTester tester, {String? url}) async {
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
        child: MaterialApp(home: AddAppPage(initialUrl: url)),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('hides the add button without a URL', (tester) async {
    await pumpPage(tester);
    expect(addFab, findsNothing);
    expect(inlineAdd, findsNothing);
  });

  testWidgets('offers an enabled add FAB for a valid URL', (tester) async {
    await pumpPage(tester, url: 'https://github.com/example/app');
    expect(addFab, findsOneWidget);
    expect(tester.widget<FloatingActionButton>(addFab).onPressed, isNotNull);
    expect(inlineAdd, findsNothing);
  });
}
