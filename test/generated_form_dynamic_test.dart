import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/generated_form_renderer.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('visibility and required rules update live', (tester) async {
    Map<String, dynamic> values = {};
    var valid = true;
    final regexField = GeneratedFormTextField(
      'regex',
      label: 'Regex',
      required: false,
    );
    regexField.visibleWhen = (v) => v['mode'] == 'regex';
    regexField.requiredWhen = (v) => v['mode'] == 'regex';
    final items = [
      [
        GeneratedFormDropdown(
          'mode',
          const [MapEntry('apk', 'APK'), MapEntry('regex', 'Regex')],
          label: 'Mode',
          value: 'apk',
          required: false,
        ),
      ],
      [regexField],
    ];
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>(
        create: (_) => SettingsProvider(),
        child: MaterialApp(
          home: Scaffold(
            body: GeneratedForm(
              items: items,
              onValueChanges: (v, isValid, _) {
                values = Map<String, dynamic>.from(v);
                valid = isValid;
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('Regex'), findsNothing);
    expect(valid, isTrue);

    await tester.tap(
      find.byWidgetPredicate((w) => w is DropdownButtonFormField),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Regex').last);
    await tester.pumpAndSettle();
    expect(find.text('Regex *'), findsOneWidget);
    expect(valid, isFalse);
    expect(values['regex'], '');

    await tester.enterText(find.byType(TextFormField), 'v(.+)');
    await tester.pump();
    expect(valid, isTrue);
    expect(values['regex'], 'v(.+)');

    await tester.tap(
      find.byWidgetPredicate((w) => w is DropdownButtonFormField),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('APK').last);
    await tester.pumpAndSettle();
    expect(find.text('Regex'), findsNothing);
    expect(valid, isTrue);
    expect(values['regex'], 'v(.+)');
  });
}
