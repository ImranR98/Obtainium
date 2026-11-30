import 'dart:async';

import 'package:flutter_fgbg/flutter_fgbg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/apps_provider_install.dart';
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

  test('waits for the user to leave and come back', () async {
    final events = StreamController<FGBGType>.broadcast();
    var returned = false;
    final wait = waitForReturnFromOtherApp(
      events.stream,
    ).then((_) => returned = true);

    events.add(FGBGType.background);
    await pumpEventQueue();
    expect(returned, isFalse);

    events.add(FGBGType.foreground);
    await wait;
    expect(returned, isTrue);
    await events.close();
  });

  test('stops waiting when the app never leaves the foreground', () async {
    final events = StreamController<FGBGType>.broadcast();
    await waitForReturnFromOtherApp(
      events.stream,
      leaveTimeout: const Duration(milliseconds: 10),
    );
    await events.close();
  });
}
