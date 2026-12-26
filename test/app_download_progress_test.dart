import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/pages/app.dart';
import 'package:obtainium/providers/apps_provider.dart';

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

  testWidgets('progress bar follows sub-percent progress (#3273)', (
    tester,
  ) async {
    final app = AppInMemory(
      const App(
        id: 'com.example.app',
        url: 'https://example.com/app',
        author: 'Example',
        name: 'Example',
        latestVersion: '1.0.0',
        apkUrls: [],
        preferredApkIndex: 0,
        additionalSettings: {},
      ),
      null,
      null,
      null,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AppDownloadProgress(app: app, onCancel: () {}),
        ),
      ),
    );
    expect(find.byType(LinearProgressIndicator), findsNothing);

    double? barValue() => tester
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .value;

    // Only the notifier changes here, nothing rebuilds the parent, as on the
    // app page between whole-percent steps.
    app
      ..downloadReceivedBytes = 1230
      ..downloadTotalBytes = 10000
      ..downloadProgress = 12.3;
    await tester.pump();
    expect(barValue(), closeTo(0.123, 1e-9));

    app
      ..downloadReceivedBytes = 1270
      ..downloadProgress = 12.7;
    await tester.pump();
    expect(barValue(), closeTo(0.127, 1e-9));

    // -1 means "installing": an indeterminate bar and no cancel button.
    app.downloadProgress = -1;
    await tester.pump();
    expect(barValue(), isNull);

    app.downloadProgress = null;
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });
}
