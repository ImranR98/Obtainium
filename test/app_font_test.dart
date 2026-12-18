import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SettingsProvider> _providerWith(Map<String, Object> prefs) async {
  SharedPreferences.setMockInitialValues(prefs);
  final provider = SettingsProvider();
  provider.prefs = await SharedPreferences.getInstance();
  return provider;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('defaults to Montserrat', () async {
    final provider = await _providerWith({});
    expect(provider.appFont, AppFont.montserrat);
  });

  test('maps the legacy useSystemFont boolean onto the new modes', () async {
    var provider = await _providerWith({'useSystemFont': true});
    expect(provider.appFont, AppFont.detectedSystem);

    provider = await _providerWith({'useSystemFont': false});
    expect(provider.appFont, AppFont.montserrat);
  });

  test('a stored appFont wins over the legacy toggle and persists', () async {
    final provider = await _providerWith({
      'useSystemFont': true,
      'appFont': AppFont.flutterDefault.name,
    });
    expect(provider.appFont, AppFont.flutterDefault);

    provider.appFont = AppFont.montserrat;
    final reloaded = SettingsProvider();
    reloaded.prefs = await SharedPreferences.getInstance();
    expect(reloaded.appFont, AppFont.montserrat);
  });

  test(
    'falls back to the legacy value for an unrecognised stored mode',
    () async {
      final provider = await _providerWith({
        'appFont': 'somethingElse',
        'useSystemFont': true,
      });
      expect(provider.appFont, AppFont.detectedSystem);
    },
  );

  test('setting appFont notifies listeners', () async {
    final provider = await _providerWith({});
    var notifications = 0;
    provider.addListener(() => notifications++);
    provider.appFont = AppFont.flutterDefault;
    expect(notifications, 1);
  });
}
