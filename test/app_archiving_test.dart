import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/unarchive_installer.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/archive_bridge.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/services/unarchive_worker.dart';
import 'package:obtainium/services/version_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAppsProvider extends ChangeNotifier implements AppsProvider {
  _TestAppsProvider(this.settingsProvider);

  @override
  Map<String, AppInMemory> apps = {};

  @override
  final SettingsProvider settingsProvider;

  @override
  bool get isBg => false;

  @override
  void notify() => notifyListeners();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

App _app({
  String id = 'com.example.app',
  String? installedVersion = '1.0.0',
  String latestVersion = '1.0.0',
  bool packageArchived = false,
  bool disabled = false,
  bool trackOnly = false,
}) => App(
  id: id,
  url: 'https://github.com/example/$id',
  author: 'Author',
  name: 'App $id',
  installedVersion: installedVersion,
  latestVersion: latestVersion,
  preferredApkIndex: 0,
  additionalSettings: {'trackOnly': trackOnly, 'versionDetection': false},
  disabled: disabled,
  packageArchived: packageArchived,
);

Future<SettingsProvider> _settings() async {
  SharedPreferences.setMockInitialValues({});
  final provider = SettingsProvider();
  provider.prefs = await SharedPreferences.getInstance();
  return provider;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('App.packageArchived', () {
    test('defaults to false and is absent from legacy JSON', () {
      final json = _app().toJson()..remove('packageArchived');
      expect(App.fromJson(json).packageArchived, isFalse);
    });

    test('round-trips through JSON and copyWith', () {
      final archived = _app(packageArchived: true);
      expect(App.fromJson(archived.toJson()).packageArchived, isTrue);
      expect(archived.copyWith().packageArchived, isTrue);
      expect(
        archived.copyWith(packageArchived: false).packageArchived,
        isFalse,
      );
    });
  });

  group('archived apps and updates', () {
    test('an archived app is never updateable', () async {
      final settings = await _settings();
      final app = _app(latestVersion: '2.0.0');
      expect(isAppUpdateable(app, settings), isTrue);
      expect(
        isAppUpdateable(app.copyWith(packageArchived: true), settings),
        isFalse,
      );
    });

    test('pending update lists skip archived apps', () async {
      final provider = _TestAppsProvider(await _settings());
      final updateable = _app(id: 'a.updateable', latestVersion: '2.0.0');
      final archived = _app(
        id: 'b.archived',
        latestVersion: '2.0.0',
        packageArchived: true,
      );
      final archivedWithoutVersion = _app(
        id: 'c.archived',
        installedVersion: null,
        packageArchived: true,
      );
      for (final app in [updateable, archived, archivedWithoutVersion]) {
        provider.apps[app.id] = AppInMemory(app, null, null, null);
      }

      expect(provider.findAppIdsWithPendingUpdates(), ['a.updateable']);
      expect(provider.findAppIdsWithPendingUpdates(installedOnly: true), [
        'a.updateable',
      ]);
      expect(
        provider.findAppIdsWithPendingUpdates(nonInstalledOnly: true),
        isEmpty,
      );
    });
  });

  group('reconcileInstallStatus with archived packages', () {
    test('keeps the installed version of an archived app', () async {
      final provider = _TestAppsProvider(await _settings());
      final result = provider.reconcileInstallStatus(
        _app(),
        null,
        packageArchived: true,
      );
      expect(result, isNotNull);
      expect(result!.installedVersion, '1.0.0');
      expect(result.packageArchived, isTrue);
    });

    test('still clears the version when the app is really gone', () async {
      final provider = _TestAppsProvider(await _settings());
      final result = provider.reconcileInstallStatus(_app(), null);
      expect(result, isNotNull);
      expect(result!.installedVersion, isNull);
      expect(result.packageArchived, isFalse);
    });

    test('clears the archived flag once the app is gone', () async {
      final provider = _TestAppsProvider(await _settings());
      final result = provider.reconcileInstallStatus(
        _app(packageArchived: true),
        null,
      );
      expect(result, isNotNull);
      expect(result!.packageArchived, isFalse);
      expect(result.installedVersion, isNull);
    });

    test('makes no change for an archived app already marked', () async {
      final provider = _TestAppsProvider(await _settings());
      expect(
        provider.reconcileInstallStatus(
          _app(packageArchived: true),
          null,
          packageArchived: true,
        ),
        isNull,
      );
    });
  });

  group('unarchive worker decisions', () {
    test('rejects missing, track-only and disabled entries', () {
      expect(unarchiveRejectionFor(null), UnarchiveRejection.noEntry);
      expect(
        unarchiveRejectionFor(_app(trackOnly: true)),
        UnarchiveRejection.trackOnly,
      );
      expect(
        unarchiveRejectionFor(_app(disabled: true)),
        UnarchiveRejection.disabled,
      );
      expect(unarchiveRejectionFor(_app()), isNull);
    });

    test('requires a non-VPN network', () {
      expect(hasUsableNetwork(const []), isFalse);
      expect(hasUsableNetwork(const [ConnectivityResult.none]), isFalse);
      expect(hasUsableNetwork(const [ConnectivityResult.vpn]), isFalse);
      expect(hasUsableNetwork(const [ConnectivityResult.wifi]), isTrue);
      expect(
        hasUsableNetwork(const [
          ConnectivityResult.vpn,
          ConnectivityResult.mobile,
        ]),
        isTrue,
      );
    });

    test('maps network failures to no connectivity', () {
      expect(
        unarchivalStatusForError(const SocketException('offline')),
        UnarchivalStatus.noConnectivity,
      );
      expect(
        unarchivalStatusForError(TimeoutException('slow')),
        UnarchivalStatus.noConnectivity,
      );
      expect(
        unarchivalStatusForError(ClientException('reset')),
        UnarchivalStatus.noConnectivity,
      );
      expect(
        unarchivalStatusForError(NoAPKError()),
        UnarchivalStatus.genericError,
      );
    });

    test('uses the Android unarchival status codes', () {
      expect(UnarchivalStatus.ok.code, 0);
      expect(UnarchivalStatus.insufficientStorage.code, 2);
      expect(UnarchivalStatus.noConnectivity.code, 3);
      expect(UnarchivalStatus.genericError.code, 100);
    });
  });

  group('native payload parsing', () {
    test('parses an unarchive request', () {
      final request = UnarchiveRequest.fromNative({
        'packageName': 'com.example.app',
        'unarchiveId': 42,
        'allUsers': true,
      });
      expect(request, isNotNull);
      expect(request!.packageName, 'com.example.app');
      expect(request.unarchiveId, 42);
      expect(request.allUsers, isTrue);
    });

    test('rejects incomplete unarchive requests', () {
      expect(UnarchiveRequest.fromNative(null), isNull);
      expect(UnarchiveRequest.fromNative({'unarchiveId': 1}), isNull);
      expect(
        UnarchiveRequest.fromNative({'packageName': '', 'unarchiveId': 1}),
        isNull,
      );
      expect(
        UnarchiveRequest.fromNative({'packageName': 'a.b', 'unarchiveId': '1'}),
        isNull,
      );
    });

    test('parses PackageInstaller results', () {
      final ok = ArchivingStatusResult.fromNative({
        'status': 0,
        'message': 'INSTALL_SUCCEEDED',
      });
      expect(ok.isSuccess, isTrue);
      expect(ok.message, 'INSTALL_SUCCEEDED');
      final failed = ArchivingStatusResult.fromNative({'status': 5});
      expect(failed.isSuccess, isFalse);
      expect(failed.status, 5);
      expect(ArchivingStatusResult.fromNative(null).isSuccess, isFalse);
    });
  });

  group('ArchiveBridge and UnarchiveInstaller', () {
    const channel = MethodChannel('dev.imranr.obtainium/archiving');
    final calls = <MethodCall>[];

    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            switch (call.method) {
              case 'isSupported':
                return true;
              case 'archivedPackages':
                return ['com.example.archived'];
              case 'beginUnarchiveSession':
                return {
                  'started': (call.arguments as Map)['expectedBytes'] < 100,
                };
              case 'installUnarchiveSession':
                final paths = (call.arguments as Map)['apkPaths'] as List;
                return {'status': paths.length == 1 ? 0 : 5, 'message': null};
              case 'reportUnarchivalStatus':
                return true;
            }
            return null;
          });
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('lists archived packages', () async {
      final bridge = ArchiveBridge.instance;
      expect(await bridge.isArchived('com.example.archived'), isTrue);
      expect(await bridge.isArchived('com.example.app'), isFalse);
    });

    test('reports statuses with their Android codes', () async {
      await ArchiveBridge.instance.reportUnarchivalStatus(
        7,
        UnarchivalStatus.noConnectivity,
      );
      final call = calls.singleWhere(
        (c) => c.method == 'reportUnarchivalStatus',
      );
      expect(call.arguments, {
        'unarchiveId': 7,
        'status': 3,
        'requiredBytes': 0,
      });
    });

    test('opens a session only when native reports it started', () async {
      const request = UnarchiveRequest(packageName: 'a.b', unarchiveId: 9);
      expect(
        await ArchiveBridge.instance.beginUnarchiveSession(
          request,
          expectedBytes: 10,
        ),
        isTrue,
      );
      expect(
        await ArchiveBridge.instance.beginUnarchiveSession(
          request,
          expectedBytes: 1000,
        ),
        isFalse,
      );
    });

    test('maps native install results to InstallResult', () async {
      final installer = UnarchiveInstaller(await _settings());
      expect(installer.modeKey, 'unarchive');
      expect(installer.wantsContainerHandoff, isFalse);
      expect(await installer.canInstallSilently(_app()), isTrue);
      final ok = await installer.installApk(['/base.apk'], appId: 'a.b');
      expect(ok.isSuccess, isTrue);
      final failed = await installer.installApk([
        '/base.apk',
        '/split.apk',
      ], appId: 'a.b');
      expect(failed.isError, isTrue);
      expect(failed.errorCode, 5);
    });
  });
}
