// Minimum update age resolution and suppression helpers.
//
// Sources may skip releases younger than the configured minimum update age
// (supply-chain delay); sources that cannot look back rely on the fetch
// suppression below and on the add-time check in [SourceProvider.getApp].

import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/services/version_service.dart';

/// Resolves the effective minimum update age (in days) for an app: the
/// per-app override when set, otherwise the global setting.
Future<int> effectiveMinUpdateAgeDays(
  Map<String, dynamic> additionalSettings, {
  SettingsProvider? settingsProvider,
}) async {
  final raw = additionalSettings['minimumUpdateAgeDays'];
  if (raw is String && raw.isNotEmpty) {
    final parsed = int.tryParse(raw);
    if (parsed != null) {
      return parsed;
    }
  }
  final sp = settingsProvider ?? SettingsProvider();
  await sp.initializeSettings();
  return sp.minimumUpdateAgeDays;
}

/// Whether [releaseDate] is younger than [minAgeDays] as of [now].
bool isReleaseTooYoung(DateTime? releaseDate, int minAgeDays, {DateTime? now}) {
  if (releaseDate == null || minAgeDays <= 0) return false;
  return (now ?? DateTime.now()).difference(releaseDate) <
      Duration(days: minAgeDays);
}

bool hasPlaceholderApkUrls(App app) =>
    app.apkUrls.isNotEmpty && app.apkUrls.first.value == 'placeholder';

bool rejectsTooYoungRelease(App? currentApp, {required bool trackOnly}) =>
    !trackOnly && (currentApp == null || hasPlaceholderApkUrls(currentApp));

/// Replaces the release-specific fields of [fetchedApp] with [currentApp]'s, so
/// the update stays suppressed until the fetched release is old enough. The
/// APK URLs must move with the version, otherwise an update made during the
/// suppression window would silently download the fresh release.
App applyMinAgeSuppression(App currentApp, App fetchedApp) {
  return fetchedApp.copyWith(
    latestVersion: currentApp.latestVersion,
    releaseDate: currentApp.releaseDate,
    changeLog: currentApp.changeLog,
    releaseUrl: currentApp.releaseUrl,
    apkUrls: currentApp.apkUrls,
    otherAssetUrls: currentApp.otherAssetUrls,
    apkSizeBytes: currentApp.apkSizeBytes,
  );
}

/// Whether the release a source returned under the minimum update age is
/// older than the version already installed. That happens when the installed
/// release is still younger than the minimum age: the source skips it and
/// returns the newest release that is old enough, which is older than what
/// is installed. Offering it would present a downgrade as an update, so it
/// is suppressed like a too-young release until a release newer than the
/// installed one passes the minimum age. Versions that cannot be ordered
/// numerically return false, matching how downgrades are hidden elsewhere.
bool fetchedReleaseIsOlderThanInstalled(App currentApp, App fetchedApp) {
  final installed = currentApp.installedVersion;
  if (installed == null) return false;
  final comparison = compareVersionsNumerically(
    installed,
    fetchedApp.latestVersion,
  );
  return comparison != null && comparison > 0;
}
