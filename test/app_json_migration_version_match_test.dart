import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/app_json_migration.dart';

Map<String, dynamic> storedApp(Map<String, dynamic> settings) => {
  'id': 'com.example.app',
  'url': 'https://github.com/example/app',
  'author': 'example',
  'name': 'App',
  'installedVersion': '1.0',
  'latestVersion': '1.0',
  'apkUrls': jsonEncode([
    ['app.apk', 'https://example.com/app.apk'],
  ]),
  'otherAssetUrls': '[]',
  'preferredApkIndex': 0,
  'additionalSettings': jsonEncode(settings),
  'pinned': false,
  'disabled': false,
  'categories': <String>[],
};

Map<String, dynamic> migratedSettings(Map<String, dynamic> settings) {
  final migrated = appJSONCompatibilityModifiers(storedApp(settings));
  return jsonDecode(migrated['additionalSettings']) as Map<String, dynamic>;
}

void main() {
  test('migrates disabled version detection to matching off', () {
    final settings = migratedSettings({
      versionDetectionSetting: false,
      useVersionCodeAsOSVersionSetting: true,
    });

    expect(
      settings[installedVersionMatchSetting],
      InstalledVersionMatch.off.name,
    );
  });

  test('migrates version-code detection to matching code', () {
    final settings = migratedSettings({
      versionDetectionSetting: true,
      useVersionCodeAsOSVersionSetting: true,
    });

    expect(
      settings[installedVersionMatchSetting],
      InstalledVersionMatch.code.name,
    );
  });

  test('defaults matching to version name', () {
    final settings = migratedSettings({
      versionDetectionSetting: true,
      useVersionCodeAsOSVersionSetting: false,
    });

    expect(
      settings[installedVersionMatchSetting],
      InstalledVersionMatch.name.name,
    );
  });

  test('does not overwrite an existing matching choice', () {
    final settings = migratedSettings({
      installedVersionMatchSetting: InstalledVersionMatch.code.name,
      versionDetectionSetting: false,
    });

    expect(
      settings[installedVersionMatchSetting],
      InstalledVersionMatch.code.name,
    );
  });

  test('replaces an invalid matching choice from legacy values', () {
    final settings = migratedSettings({
      installedVersionMatchSetting: 'bogus',
      versionDetectionSetting: false,
    });

    expect(
      settings[installedVersionMatchSetting],
      InstalledVersionMatch.off.name,
    );
  });
}
