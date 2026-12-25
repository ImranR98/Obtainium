import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/main.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _traditionalChinese = Locale.fromSubtags(
  languageCode: 'zh',
  scriptCode: 'Hant',
  countryCode: 'TW',
);

class _EmptyAssetLoader extends AssetLoader {
  const _EmptyAssetLoader();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async => {};
}

Locale _locale(String language, [String? script, String? country]) =>
    Locale.fromSubtags(
      languageCode: language,
      scriptCode: script,
      countryCode: country,
    );

void main() {
  test(
    'devices set to Traditional Chinese get the Traditional translation',
    () {
      for (final device in [
        _locale('zh', 'Hant', 'TW'),
        _locale('zh', 'Hant', 'HK'),
        _locale('zh', 'Hant', 'MO'),
        _locale('zh', null, 'TW'),
        _locale('zh', null, 'HK'),
        _locale('zh', null, 'MO'),
        _locale('zh', 'Hant'),
      ]) {
        expect(
          supportedLocaleFor(device),
          _traditionalChinese,
          reason: '$device',
        );
      }
    },
  );

  test('devices set to Simplified Chinese get the Simplified translation', () {
    for (final device in [
      _locale('zh', 'Hans', 'CN'),
      _locale('zh', 'Hans', 'HK'),
      _locale('zh', null, 'CN'),
      _locale('zh'),
    ]) {
      expect(supportedLocaleFor(device), const Locale('zh'), reason: '$device');
    }
  });

  test('other devices keep their language', () {
    expect(
      supportedLocaleFor(_locale('pt', null, 'BR')),
      _locale('pt', null, 'BR'),
    );
    expect(supportedLocaleFor(_locale('pt', null, 'PT')), const Locale('pt'));
    expect(
      supportedLocaleFor(_locale('pt', 'Latn', 'BR')),
      const Locale('pt', 'BR'),
    );
    expect(supportedLocaleFor(_locale('en', null, 'HK')), const Locale('en'));
    expect(supportedLocaleFor(_locale('en', null, 'US')), const Locale('en'));
    expect(supportedLocaleFor(_locale('fi', null, 'FI')), isNull);
  });

  test(
    'every supported locale survives being saved as the forced locale',
    () async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsProvider();
      settings.prefs = await SharedPreferences.getInstance();
      for (final entry in supportedLocales) {
        settings.forcedLocale = entry.key;
        expect(settings.forcedLocale, entry.key);
      }
    },
  );

  test(
    'a Traditional Chinese choice saved by an older version is kept',
    () async {
      SharedPreferences.setMockInitialValues({'forcedLocale': 'zh-Hant_TW'});
      final settings = SettingsProvider();
      settings.prefs = await SharedPreferences.getInstance();
      expect(settings.forcedLocale, _traditionalChinese);
    },
  );

  Future<BuildContext> pumpLocalized(
    WidgetTester tester,
    List<Locale> locales,
  ) async {
    await EasyLocalization.ensureInitialized();
    late BuildContext context;
    await tester.pumpWidget(
      EasyLocalization(
        supportedLocales: locales,
        path: localeDir,
        fallbackLocale: fallbackLocale,
        assetLoader: const _EmptyAssetLoader(),
        child: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.pump();
    expect(context.deviceLocale, const Locale('en', 'US'));
    return context;
  }

  testWidgets(
    'following the system replaces another locale of the same language',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final settings = SettingsProvider();
      settings.prefs = await SharedPreferences.getInstance();
      final context = await pumpLocalized(
        tester,
        supportedLocales.map((e) => e.key).toList(),
      );
      unawaited(context.setLocale(const Locale('en', 'EO')));
      await tester.pump();
      expect(context.locale, const Locale('en', 'EO'));

      settings.applyLocale(context);
      await tester.pump();
      expect(context.locale, const Locale('en'));
    },
  );

  testWidgets('a forced locale wins over the device', (tester) async {
    SharedPreferences.setMockInitialValues({'forcedLocale': 'zh-Hant-TW'});
    final settings = SettingsProvider();
    settings.prefs = await SharedPreferences.getInstance();
    final context = await pumpLocalized(
      tester,
      supportedLocales.map((e) => e.key).toList(),
    );

    settings.applyLocale(context);
    await tester.pump();
    expect(context.locale, _traditionalChinese);
  });

  testWidgets('resetting uses our own match for the device', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final context = await pumpLocalized(tester, const [
      Locale('en', 'US'),
      Locale('en'),
    ]);
    expect(context.locale, const Locale('en', 'US'));

    SettingsProvider().resetLocaleSafe(context);
    await tester.pump();
    expect(context.locale, const Locale('en'));
  });
}
