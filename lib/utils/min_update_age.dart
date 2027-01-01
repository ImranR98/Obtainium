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

bool _installedIsNewerThan(App currentApp, String version) {
  final installed = currentApp.installedVersion;
  if (installed == null) return false;
  final comparison = compareVersionsNumerically(installed, version);
  return comparison != null && comparison > 0;
}

/// Whether the release a source returned under the minimum update age is
/// older than the version already installed. That happens when the installed
/// release is still younger than the minimum age: the source skips it and
/// returns the newest release that is old enough, which is older than what
/// is installed.
///
/// Pseudo-versions carry no real ordering, so this never applies when either
/// side is pseudo (track-only, release-date or pseudo version source, a
/// persisted pseudo flag such as the HTML auto-fallback, or version
/// detection off), including transitions into or out of those modes.
/// Versions that cannot be ordered numerically also return false, matching
/// how downgrades are hidden elsewhere.
bool fetchedReleaseIsOlderThanInstalled(App currentApp, App fetchedApp) {
  if (isVersionPseudo(currentApp) || isVersionPseudo(fetchedApp)) {
    return false;
  }
  return _installedIsNewerThan(currentApp, fetchedApp.latestVersion);
}

bool _currentLatestIsOlderThanInstalled(App currentApp, App fetchedApp) {
  if (isVersionPseudo(currentApp) || isVersionPseudo(fetchedApp)) {
    return false;
  }
  return _installedIsNewerThan(currentApp, currentApp.latestVersion);
}

/// Whether a fetched release should be suppressed by the minimum update age:
/// either it is younger than the minimum age, or it is an older release than
/// the installed one (see [fetchedReleaseIsOlderThanInstalled]).
///
/// The older-release case only applies when downgrades are hidden, matching
/// `isAppUpdateable`: with downgrades shown, an older release stays offered.
/// It also applies when the fetched version equals the stored latest
/// version, so stale stored metadata (installed newer than the stored
/// latest) is repaired instead of being kept forever.
bool shouldSuppressForMinAge({
  required App currentApp,
  required App fetchedApp,
  required int minAgeDays,
  required bool hideDowngrades,
  DateTime? now,
}) {
  if (minAgeDays <= 0) return false;
  if (hideDowngrades &&
      fetchedReleaseIsOlderThanInstalled(currentApp, fetchedApp)) {
    return true;
  }
  if (fetchedApp.latestVersion == currentApp.latestVersion) return false;
  return isReleaseTooYoung(fetchedApp.releaseDate, minAgeDays, now: now);
}

/// Replaces the release-specific fields of [fetchedApp] with [currentApp]'s, so
/// the update stays suppressed until the fetched release is old enough. The
/// APK URLs must move with the version, otherwise an update made during the
/// suppression window would silently download the fresh release.
///
/// When the stored latest version is itself older than the installed version
/// (stale metadata from before this suppression existed), copying it would
/// keep offering the older release. The latest version is then repaired to
/// the installed version and the older release's APK URLs and metadata are
/// cleared rather than presented as the installed release, until a release
/// that passes the minimum age is fetched.
App applyMinAgeSuppression(
  App currentApp,
  App fetchedApp, {
  bool hideDowngrades = true,
}) {
  if (hideDowngrades &&
      _currentLatestIsOlderThanInstalled(currentApp, fetchedApp)) {
    return fetchedApp.copyWith(
      latestVersion: currentApp.installedVersion!,
      releaseDate: null,
      changeLog: null,
      releaseUrl: null,
      apkUrls: const [],
      otherAssetUrls: const [],
      apkSizeBytes: null,
      preferredApkIndex: 0,
    );
  }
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
