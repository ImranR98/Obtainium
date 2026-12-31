import 'dart:async';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/services/app_list_subscriptions.dart';

const _fetchTimeout = Duration(seconds: 30);

/// Serializes syncs, so that two never apply the same change.
Future<void> _runningSync = Future.value();

/// App list subscriptions for [AppsProvider].
extension AppsProviderSubscriptions on AppsProvider {
  /// Adds a subscription without syncing it. Throws if [url] is unsupported.
  void addSubscription(String url) {
    resolveAppListUrl(url);
    final urls = settingsProvider.appListSubscriptions;
    if (!urls.contains(url)) {
      settingsProvider.appListSubscriptions = [...urls, url];
    }
  }

  /// Removes a subscription. The apps it added are kept.
  Future<void> removeSubscription(String url) async {
    settingsProvider.appListSubscriptions = settingsProvider
        .appListSubscriptions
        .where((e) => e != url)
        .toList();
    await AppListSubscriptionStore.instance.remove(url);
  }

  /// Fetches all subscribed lists and applies what their publishers changed.
  /// Returns the IDs of the added and changed apps.
  ///
  /// Never throws: failures are logged and recorded in the subscription, so
  /// that they cannot get in the way of update checks. Unless called by a check
  /// itself ([duringCheck]), a running one is waited for, as its results would
  /// overwrite the changes.
  Future<List<String>> syncSubscriptions({bool duringCheck = false}) async {
    if (settingsProvider.appListSubscriptions.isEmpty) return [];
    while (!duringCheck && updateCheckCompleter != null) {
      await updateCheckCompleter!.future.catchError((_) => <App>[]);
    }
    final sync = _runningSync.then((_) => _syncSubscriptions()).catchError((e) {
      AppLogger.error(e, message: 'App list subscription sync failed');
      return <String>[];
    });
    _runningSync = sync;
    return sync;
  }

  Future<List<String>> _syncSubscriptions() async {
    final urls = settingsProvider.appListSubscriptions;
    final store = AppListSubscriptionStore.instance;
    // A subscription can be removed while its list is being fetched.
    List<AppListSubscription> current(List<AppListSubscription> all) => all
        .where((s) => settingsProvider.appListSubscriptions.contains(s.url))
        .toList();
    final fetched = <String, List<AppListEntry>>{};
    final errors = <String, String>{};
    await Future.wait(
      urls.map((url) async {
        try {
          fetched[url] = parseAppList(
            await fetchAppList(url).timeout(_fetchTimeout),
          );
        } catch (e) {
          AppLogger.warn('Failed to fetch app list $url: $e');
          errors[url] = e.toString();
        }
      }),
    );

    if (isBg) {
      // Preferences are cached per isolate: notice a removal in the app.
      await settingsProvider.prefs?.reload();
    } else {
      await ready;
    }
    final subscriptions = await store.load(urls);
    // The background isolate synced since the apps were loaded: pick up its
    // changes, as saving the outdated apps later would undo them for good.
    if (subscriptions.any(
      (s) => appsReadAt != null && s.lastSync?.isAfter(appsReadAt!) == true,
    )) {
      await loadApps();
    }
    await waitForAppsToLoad();

    final plan = planSubscriptionSync(current(subscriptions), fetched, errors, {
      for (final app in apps.values) app.app.id: app.app,
    });
    try {
      final changed = await Future.wait(
        plan.changed.map(
          (entry) async => applySubscribedApp(
            entry,
            current: apps[entry.id]?.app,
            deviceInstalledVersion: realInstalledVersionOf(
              entry,
              await getInstalledInfo(entry.id),
            ),
          ),
        ),
      );
      if (changed.isNotEmpty) await saveApps(changed, onlyIfExists: false);
    } catch (e) {
      // Nothing is recorded as applied, so the next sync tries again.
      await store.save([
        for (final s in current(subscriptions))
          s.withError(errors[s.url] ?? e.toString()),
      ]);
      rethrow;
    }
    await store.save(current(plan.subscriptions));
    appsReadAt = DateTime.now();
    final changedIds = plan.changed.map((app) => app.id).toList();
    if (changedIds.isNotEmpty) {
      AppLogger.info('Applied from app lists: ${changedIds.join(', ')}');
    }
    return changedIds;
  }
}
