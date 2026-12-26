import 'package:android_package_manager/android_package_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/pages/app_additional_options.dart';
import 'package:obtainium/providers/app_json_migration.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';

class _InstalledPackage extends PackageInfo {
    const _InstalledPackage({
        String versionName = '142.2',
        super.versionCode,
        super.lastUpdateTime,
    })
        : super(
            installLocation: AndroidInstallLocation.auto,
            versionName: versionName,
        );
}

class _Apps extends Fake implements AppsProvider {
    @override
    bool get isBg => false;

    @override
    Map<String, AppInMemory> apps = {};

    @override
    final SettingsProvider settingsProvider = SettingsProvider();
}

App _app(Map<String, dynamic> settings) => App(
    id: 'com.example.app',
    url: 'https://github.com/example/app',
    author: 'example',
    name: 'App',
    installedVersion: '142.1',
    latestVersion: '142.2',
    preferredApkIndex: 0,
    additionalSettings: settings,
);

void main() {
    TestWidgetsFlutterBinding.ensureInitialized();
    final github = GitHub();
    final capabilities = github.versionCapabilities;
    const enable = {'githubActionsEnabled': true};
    const disable = {'githubActionsEnabled': false};

    test('switching modes preserves unsaved release choices across a reload', () {
        final actions = GitHub.mergeActionsFormValues(github, {
            versionSourceSetting: 'releaseTitle',
            compareInstalledVersionSetting: true,
            installedVersionMatchChoiceSetting: 'code',
            'versionExtractionRegEx': r'^\d+',
            'githubActionsArtifactName': 'normal',
        }, enable);
        applyVersionUiValues(actions, capabilities);
        expect(actions[installedVersionMatchSetting], 'off');
        expect(actions[versionSourceSetting], 'source');
        expect(actions['versionExtractionRegEx'], isEmpty);
        expect(actions.keys.where(versionUiOnlySettingKeys.contains), isEmpty);
        final reloaded = appFromStoredJson(_app(actions).toJson());
        final restored = GitHub.mergeActionsFormValues(
            github, reloaded.additionalSettings, disable,
        );
        applyVersionUiValues(restored, capabilities);
        expect(restored[versionSourceSetting], 'releaseTitle');
        expect(restored[installedVersionMatchSetting], 'code');
        expect(restored['versionExtractionRegEx'], r'^\d+');
        expect(restored['githubActionsArtifactName'], 'normal');
    });

    test('V11 release date and matching backups survive repeated migration', () {
        final legacy = _app({
            ...enable,
            'versionDetection': false,
            'githubActionsRelease_versionDetection': true,
            'githubActionsRelease_useVersionCodeAsOSVersion': false,
            'githubActionsRelease_releaseDateAsVersion': true,
            'versionExtractionRegEx': r'^\d+',
        });
        final first = appFromStoredJson(legacy.toJson());
        final second = appFromStoredJson(first.toJson());
        expect(second.additionalSettings, first.additionalSettings);
        expect(second.additionalSettings[installedVersionMatchSetting], 'off');
        expect(second.additionalSettings[versionSourceSetting], 'source');
        final restored = GitHub.mergeActionsFormValues(
            github, second.additionalSettings, disable,
        );
        expect(restored[versionSourceSetting], 'releaseDate');
        expect(restored['releaseDateAsVersion'], isTrue);
        expect(restored[installedVersionMatchSetting], 'name');
        expect(restored['versionExtractionRegEx'], r'^\d+');
    });

    test('a stale add or edit form cannot reactivate release settings', () {
        final values = <String, dynamic>{
            ...enable,
            versionSourceSetting: 'releaseDate',
            compareInstalledVersionSetting: true,
        };
        applyVersionUiValues(values, capabilities);
        GitHub.normalizeActionsVersion(github, values);
        expect(resolveVersionSource(capabilities, values), VersionSource.source);
        expect(resolveVersionPlan(capabilities, values).matchingEnabled, isFalse);
        expect(values['releaseDateAsVersion'], isFalse);
    });

    test('the Actions form hides only release-specific controls', () {
        final rows = github.combinedAppSpecificSettingFormItems;
        final visible = GitHub.visibleActionsFormItems(rows, github, enable);
        final keys = visible.expand((row) => row).map((item) => item.key);
        expect(keys, containsAll(['githubActionsEnabled', 'trackOnly']));
        for (final key in const [
            versionSourceSetting, compareInstalledVersionSetting,
            'includePrereleases', 'apkFilterRegEx',
        ]) {
            expect(keys, isNot(contains(key)));
        }
        expect(GitHub.visibleActionsFormItems(rows, github, disable), same(rows));
    });

    test('a release warning is suspended until Releases is restored', () {
        final release = autoDisableVersionDetection(_app({}));
        final actions = GitHub.mergeActionsFormValues(
            github, release.additionalSettings, enable,
        );
        expect(activeAutoDisabledSettingNotices(_app(actions)), isEmpty);
        final restored = GitHub.mergeActionsFormValues(github, actions, disable);
        expect(activeAutoDisabledSettingNotices(_app(restored)),
            containsPair(versionDetectionSetting, versionFormatMismatchReason));
    });

    test('a matching APK version and a release regex cannot hide a rerun', () {
        final settings = GitHub.mergeActionsFormValues(
            github, {'versionExtractionRegEx': r'^\d+'}, enable,
        );
        final app = _app(settings);
        final provider = _Apps();
        const installed = _InstalledPackage();
        final checked = provider.reconcileInstallStatus(app, installed) ?? app;
        expect(checked.installedVersion, '142.1');
        provider.apps[app.id] = AppInMemory(checked, null, installed, null);
        expect(provider.findAppIdsWithPendingUpdates(installedOnly: true), [app.id]);
        final removed = provider.reconcileInstallStatus(app, null);
        expect(removed, isNotNull);
        expect(removed!.installedVersion, isNull);
    });

    test('leaving Actions drops a pending run even if no release is found', () {
        final actions = GitHub.mergeActionsFormValues(github, {}, enable);
        final pending = _app(actions).copyWith(
            installedVersion: '2.1',
            latestVersion: '3.1',
            apkUrls: const [MapEntry('fixture.zip', 'https://example.org/run')],
            releaseUrl: 'https://github.com/example/app/actions/runs/3',
            lastUpdateCheck: DateTime.utc(2026),
            pinned: true,
        );
        const installed = _InstalledPackage();
        final current = AppInMemory(pending, null, installed, null);
        final provider = _Apps();
        provider.apps[pending.id] = current;
        expect(provider.findAppIdsWithPendingUpdates(installedOnly: true), [pending.id]);

        final release = GitHub.mergeActionsFormValues(github, actions, disable);
        applyVersionUiValues(release, capabilities);
        final next = githubModeSwitchPlaceholder(github, current, release)!;
        final saved = appFromStoredJson(next.toJson());
        final checked = provider.reconcileInstallStatus(saved, installed) ?? saved;
        final restored = current.copyWith(app: checked);
        provider.apps[pending.id] = restored;
        expect(checked.installedVersion, '2.1');
        expect(checked.latestVersion, '2.1');
        expect(installedVersionMatchingEnabled(checked.settings), isTrue);
        expect(activeAutoDisabledSettingNotices(checked), isEmpty);
        expect(checked.releaseUrl, isNull);
        expect(checked.lastUpdateCheck, isNull);
        expect(checked.pinned, isTrue);
        expect(restored.needsRefreshBeforeDownload, isTrue);
        expect(checked.apkUrls.single.value, 'placeholder');
        expect(provider.findAppIdsWithPendingUpdates(installedOnly: true), isEmpty);

        expect(checked.settings.getBool(GitHub.awaitingReleaseSetting), isTrue);
        final failed = checked.copyWith(
            lastUpdateCheck: DateTime.utc(2026, 1, 2),
            consecutiveFailedChecks: 1,
        );
        final reloaded = appFromStoredJson(failed.toJson());
        expect(provider.reconcileInstallStatus(reloaded, installed), isNull);
        const releaseInstalled = _InstalledPackage(versionName: '1.0.3');
        final fetched = reloaded.copyWith(
            latestVersion: '1.0.4',
            apkUrls: const [MapEntry('app.apk', 'https://example.org/app.apk')],
        );
        final reconciled =
            provider.reconcileInstallStatus(fetched, releaseInstalled) ?? fetched;
        expect(reconciled.additionalSettings, isNot(contains(GitHub.awaitingReleaseSetting)));
        expect(provider.reconcileInstallStatus(reconciled, releaseInstalled), isNull);
        expect(reconciled.installedVersion, '1.0.3');
        expect(installedVersionMatchingEnabled(reconciled.settings), isTrue);
        expect(activeAutoDisabledSettingNotices(reconciled), isEmpty);
        provider.apps[pending.id] = AppInMemory(
            reconciled, null, releaseInstalled, null,
        );
        expect(provider.findAppIdsWithPendingUpdates(installedOnly: true), [pending.id]);
    });

    test('reset install status survives switching off Actions when no release is found', () {
        final actions = GitHub.mergeActionsFormValues(github, {}, enable);
        final reset = _app(actions).copyWith(installedVersion: null);
        const installed = _InstalledPackage();
        final current = AppInMemory(reset, null, installed, null);
        final provider = _Apps();

        final release = GitHub.mergeActionsFormValues(github, actions, disable);
        applyVersionUiValues(release, capabilities);
        final next = githubModeSwitchPlaceholder(github, current, release)!;
        final saved = appFromStoredJson(next.toJson());
        final checked = provider.reconcileInstallStatus(saved, installed) ?? saved;
        expect(checked.installedVersion, isNull);
        expect(checked.apkUrls.single.value, 'placeholder');

        // Once a real release is fetched, upstream reconciliation populates it.
        final fetched = checked.copyWith(
            latestVersion: '142.3',
            apkUrls: const [MapEntry('app.apk', 'https://example.org/app.apk')],
        );
        final reconciled =
            provider.reconcileInstallStatus(fetched, installed) ?? fetched;
        expect(reconciled.installedVersion, installed.versionName);
    });

    test('the first release respects disabled matching and version code', () {
        const installed = _InstalledPackage(versionName: '1.0.3', versionCode: 3);
        final provider = _Apps();
        for (final match in [InstalledVersionMatch.off, InstalledVersionMatch.code]) {
            final actions = GitHub.mergeActionsFormValues(
                github, {installedVersionMatchSetting: match.name}, enable,
            );
            final current = AppInMemory(_app(actions), null, installed, null);
            final release = GitHub.mergeActionsFormValues(github, actions, disable);
            applyVersionUiValues(release, capabilities);
            final next = githubModeSwitchPlaceholder(github, current, release)!;
            final fetched = next.copyWith(
                latestVersion: '4',
                apkUrls: const [MapEntry('app.apk', 'https://example.org/app.apk')],
            );
            final checked = provider.reconcileInstallStatus(fetched, installed) ?? fetched;
            expect(checked.installedVersion,
                match == InstalledVersionMatch.code ? '3' : '142.1');
            expect(installedVersionMatchOf(checked.settings), match);
            expect(checked.additionalSettings, isNot(contains(GitHub.awaitingReleaseSetting)));
        }
    });

    test('returning to Actions cancels the wait for a release', () {
        final actions = GitHub.mergeActionsFormValues(github, {}, enable);
        const installed = _InstalledPackage();
        final current = AppInMemory(_app(actions), null, installed, null);
        final release = GitHub.mergeActionsFormValues(github, actions, disable);
        final waiting = githubModeSwitchPlaceholder(github, current, release)!;
        final saved = appFromStoredJson(waiting.toJson());
        final back = GitHub.mergeActionsFormValues(github, saved.additionalSettings, enable);
        final next = githubModeSwitchPlaceholder(github, current.copyWith(app: saved), back)!;
        expect(next.additionalSettings, isNot(contains(GitHub.awaitingReleaseSetting)));
        expect(next.installedVersion, '142.1');
        expect(_Apps().reconcileInstallStatus(next, installed), isNull);
    });

    test('an ordinary GitHub placeholder still uses upstream reconciliation', () {
        final ordinary = _app({}).copyWith(
            installedVersion: null,
            apkUrls: const [MapEntry('placeholder', 'placeholder')],
        );
        const installed = _InstalledPackage();
        final checked = _Apps().reconcileInstallStatus(ordinary, installed);
        expect(checked?.installedVersion, installed.versionName);
    });

    group('remembering the installed Actions run', () {
        const installed = _InstalledPackage(versionName: '1.0.3', lastUpdateTime: 100);
        const updated = _InstalledPackage(versionName: '1.0.3', lastUpdateTime: 200);
        final provider = _Apps();

        App toggle(App app, PackageInfo? info, Map<String, dynamic> values) {
            final settings = GitHub.mergeActionsFormValues(
                github, app.additionalSettings, values,
            );
            applyVersionUiValues(settings, capabilities);
            final next = githubModeSwitchPlaceholder(
                github, AppInMemory(app, null, info, null), settings,
            )!;
            return appFromStoredJson(next.toJson());
        }

        App leaveActions({PackageInfo? info = installed, bool fetch = true}) {
            final actions = GitHub.mergeActionsFormValues(github, {}, {
                ...enable,
                'githubActionsWorkflow': 'build.yml',
                'githubActionsBranch': 'main',
                'githubActionsArtifactName': 'normal',
            });
            final waiting = toggle(_app(actions), info, disable);
            if (!fetch) return waiting;
            final fetched = waiting.copyWith(
                latestVersion: '1.0.4',
                apkUrls: const [MapEntry('app.apk', 'https://example.org/app.apk')],
            );
            final release = provider.reconcileInstallStatus(fetched, info) ?? fetched;
            return appFromStoredJson(release.toJson());
        }

        test('a successful release check and reload preserve only the installed run', () {
            final release = leaveActions();
            expect(release.installedVersion, '1.0.3');
            expect(release.additionalSettings, isNot(contains(GitHub.awaitingReleaseSetting)));
            final back = toggle(release, installed, enable);
            expect(back.installedVersion, '142.1');
            expect(back.latestVersion, '142.1');
            expect(back.apkUrls.single.value, 'placeholder');
            expect(back.additionalSettings, isNot(contains(GitHub.installedRunSetting)));
            provider.apps[back.id] = AppInMemory(
                back.copyWith(latestVersion: '142.2'), null, installed, null,
            );
            expect(provider.findAppIdsWithPendingUpdates(installedOnly: true), [back.id]);
        });

        test('reinstall, missing metadata, reset and uninstall invalidate the run', () {
            final release = leaveActions();
            for (final info in [updated, const _InstalledPackage(), null]) {
                expect(toggle(release, info, enable).installedVersion, '1.0.3');
            }
            final newer = release.copyWith(installedVersion: '1.0.4');
            expect(toggle(newer, updated, enable).installedVersion, '1.0.4');
            final reset = release.copyWith(installedVersion: null);
            final checked = provider.reconcileInstallStatus(reset, installed) ?? reset;
            expect(checked.additionalSettings, isNot(contains(GitHub.installedRunSetting)));
            expect(toggle(checked, installed, enable).installedVersion, '1.0.3');
            final removed = provider.reconcileInstallStatus(release, null)!;
            expect(removed.additionalSettings, isNot(contains(GitHub.installedRunSetting)));
            expect(toggle(removed, installed, enable).installedVersion, isNull);
            final unknown = leaveActions(info: const _InstalledPackage(versionName: '1.0.3'));
            expect(toggle(unknown, installed, enable).installedVersion, '1.0.3');
        });

        test('a changed workflow, branch or artifact cannot inherit a run', () {
            final release = leaveActions();
            for (final key in ['Workflow', 'Branch', 'ArtifactName', 'Events', 'ApkPattern']) {
                final back = toggle(release, installed, {...enable, 'githubActions$key': 'other'});
                expect(back.installedVersion, '1.0.3');
                expect(back.additionalSettings, isNot(contains(GitHub.installedRunSetting)));
            }
        });

        test('returning before a release keeps the run only for the same install', () {
            final waiting = leaveActions(fetch: false);
            expect(toggle(waiting, installed, enable).installedVersion, '142.1');
            expect(toggle(waiting, updated, enable).installedVersion, '1.0.3');
            expect(toggle(waiting, null, enable).installedVersion, isNull);
        });
    });

    test('entering Actions clears release files and skips without installing', () {
        final release = _app({latestVersionIsPseudoSetting: true}).copyWith(
            installedVersion: null,
            apkUrls: const [MapEntry('old.apk', 'https://example.org/old.apk')],
            otherAssetUrls: const [MapEntry('notes', 'https://example.org/notes')],
            skippedVersion: '142.2',
        );
        final current = AppInMemory(release, null, null, null);
        final actions = GitHub.mergeActionsFormValues(
            github, release.additionalSettings, enable,
        );
        final next = githubModeSwitchPlaceholder(github, current, actions)!;
        expect(next.installedVersion, isNull);
        expect(next.latestVersion, isNot(release.latestVersion));
        expect(next.skippedVersion, isNull);
        expect(next.otherAssetUrls, isEmpty);
        expect(next.apkUrls.single.value, 'placeholder');
        expect(persistedVersionIsPseudo(next.settings), isNull);
        expect(installedVersionMatchingEnabled(next.settings), isFalse);
    });

    test('same-mode edits and custom hosts keep the cached update', () {
        for (final mode in [enable, disable]) {
            final current = AppInMemory(_app(mode), null, null, null);
            expect(githubModeSwitchPlaceholder(github, current, {
                ...mode, 'trackOnly': true,
            }), isNull);
        }
        final current = AppInMemory(_app(disable), null, null, null);
        expect(githubModeSwitchPlaceholder(
            GitHub(hostChanged: true), current, enable,
        ), isNull);
    });

    test('ordinary and custom-host GitHub settings stay intact', () {
        final release = <String, dynamic>{
            versionSourceSetting: 'releaseDate',
            installedVersionMatchSetting: 'code',
        };
        final original = Map<String, dynamic>.from(release);
        GitHub.normalizeActionsVersion(github, release);
        expect(release, original);
        final custom = <String, dynamic>{...release, ...enable};
        GitHub.normalizeActionsVersion(GitHub(hostChanged: true), custom);
        expect(custom, {...original, ...enable});
    });
}
