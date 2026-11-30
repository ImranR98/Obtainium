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

  test('defaults to Verified Apps', () async {
    final provider = await _providerWith({});
    expect(provider.verificationShareMode, VerificationShareMode.verifiedApps);
  });

  test('maps the legacy toggle onto the new modes', () async {
    var provider = await _providerWith({
      'beforeNewInstallsShareToAppVerifier': true,
    });
    expect(provider.verificationShareMode, VerificationShareMode.verifiedApps);

    provider = await _providerWith({
      'beforeNewInstallsShareToAppVerifier': false,
    });
    expect(provider.verificationShareMode, VerificationShareMode.none);
  });

  test('a stored mode wins over the legacy toggle and persists', () async {
    final provider = await _providerWith({
      'beforeNewInstallsShareToAppVerifier': false,
    });
    provider.verificationShareMode = VerificationShareMode.anyApp;

    final reloaded = SettingsProvider();
    reloaded.prefs = await SharedPreferences.getInstance();
    expect(reloaded.verificationShareMode, VerificationShareMode.anyApp);
  });

  test('falls back when the stored mode is not recognised', () async {
    final provider = await _providerWith({
      'verificationShareMode': 'somethingElse',
      'beforeNewInstallsShareToAppVerifier': false,
    });
    expect(provider.verificationShareMode, VerificationShareMode.none);
  });
}
