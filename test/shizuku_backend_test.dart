import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/installer.dart';
import 'package:obtainium/installers/shizuku_installer.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shizuku_apk_installer/shizuku_apk_installer_platform_interface.dart';

class _FakeShizukuPlatform extends ShizukuApkInstallerPlatform {
  String? mode;
  String? permissionResult = 'granted_adb';
  int checkCalls = 0;
  int servicesNotFoundFailures = 0;
  final installs =
      <({List<String> uris, String source, bool requestUpdateOwnership})>[];

  @override
  Future<void> setInstallerMode(String mode) async {
    this.mode = mode;
  }

  @override
  Future<String?> checkPermission() async {
    checkCalls++;
    if (servicesNotFoundFailures > 0) {
      servicesNotFoundFailures--;
      return 'services_not_found';
    }
    return permissionResult;
  }

  @override
  Future<int?> installAPKs(
    List<String> apkFilesURIs,
    String fakeInstallSource, {
    String? packageName,
    bool requestUpdateOwnership = false,
  }) async {
    installs.add((
      uris: apkFilesURIs,
      source: fakeInstallSource,
      requestUpdateOwnership: requestUpdateOwnership,
    ));
    return 0;
  }
}

/// Handles calls like the plugin does: a call made while an install or a
/// permission check is running cancels that one, which then never answers, and
/// fails itself.
class _BusyShizukuPlatform extends ShizukuApkInstallerPlatform {
  Completer<Object?>? _job;
  final installs = <String>[];
  int cancelled = 0;

  void _rejectIfBusy() {
    if (_job == null) return;
    _job = null;
    cancelled++;
    throw PlatformException(code: 'cancelled', message: 'Job cancelled');
  }

  Future<Object?> _start() {
    _rejectIfBusy();
    return (_job = Completer<Object?>()).future;
  }

  void finish(Object? result) {
    final job = _job!;
    _job = null;
    job.complete(result);
  }

  @override
  Future<void> setInstallerMode(String mode) async => _rejectIfBusy();

  @override
  Future<String?> checkPermission() async {
    final answer = _start();
    finish('granted_adb');
    return await answer as String?;
  }

  @override
  Future<int?> installAPKs(
    List<String> apkFilesURIs,
    String fakeInstallSource, {
    String? packageName,
    bool requestUpdateOwnership = false,
  }) async {
    final answer = _start();
    installs.add(apkFilesURIs.first);
    return await answer as int?;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeShizukuPlatform fake;
  late SettingsProvider settings;

  setUp(() async {
    fake = _FakeShizukuPlatform();
    ShizukuApkInstallerPlatform.instance = fake;
    SharedPreferences.setMockInitialValues({});
    settings = SettingsProvider();
    settings.prefs = await SharedPreferences.getInstance();
  });

  test('default backend is auto and is passed to the plugin', () async {
    expect(settings.shizukuInstallerMode, 'auto');
    expect(await ShizukuInstaller(settings).checkPermission(), isTrue);
    expect(fake.mode, 'auto');
  });

  test('explicit backends are passed to the plugin', () async {
    settings.shizukuInstallerMode = 'dhizuku';
    await ShizukuInstaller(settings).checkPermission();
    expect(fake.mode, 'dhizuku');

    settings.shizukuInstallerMode = 'shizuku';
    await ShizukuInstaller(settings).checkPermission();
    expect(fake.mode, 'shizuku');
  });

  test('ensurePermission retries a transient missing binder', () async {
    fake.servicesNotFoundFailures = 2;

    await ShizukuInstaller(settings).ensurePermission();

    expect(fake.checkCalls, 3);
  });

  test('ensurePermission surfaces persistent backend errors', () async {
    fake.permissionResult = 'services_not_found';
    await expectLater(
      ShizukuInstaller(settings).ensurePermission(),
      throwsA(isA<ObtainiumError>()),
    );
    expect(fake.checkCalls, 4);
  });

  test('each single or split install forwards its selected source', () async {
    final installer = ShizukuInstaller(settings);
    for (final source in [
      '',
      'com.android.vending',
      'com.sec.android.app.samsungapps',
      '',
    ]) {
      expect(
        (await installer.installApk(
          ['/tmp/base.apk'],
          appId: 'com.example.app',
          installOptions: {'installerPackageName': source},
        )).isSuccess,
        isTrue,
      );
    }
    await installer.installApk(
      ['/tmp/base.apk', '/tmp/split.apk'],
      appId: 'com.example.app',
      installOptions: {
        'installerPackageName': 'com.sec.android.app.samsungapps',
      },
    );
    expect(fake.installs.map((i) => i.source), [
      '',
      'com.android.vending',
      'com.sec.android.app.samsungapps',
      '',
      'com.sec.android.app.samsungapps',
    ]);
    expect(fake.installs.last.uris, [
      'file:///tmp/base.apk',
      'file:///tmp/split.apk',
    ]);
  });

  test('forwards update ownership for new installs only', () async {
    final installer = ShizukuInstaller(settings);
    await installer.installApk(
      ['/tmp/base.apk'],
      appId: 'com.example.app',
      installOptions: {'requestUpdateOwnership': true},
    );
    await installer.installApk(
      ['/tmp/base.apk'],
      appId: 'com.example.app',
      installOptions: {'requestUpdateOwnership': false},
    );
    expect(fake.installs.map((i) => i.requestUpdateOwnership), [true, false]);
  });

  test('Galaxy Store spoofing is rejected for the Dhizuku backend', () async {
    settings.shizukuInstallerMode = 'dhizuku';
    fake.permissionResult = 'granted_owner';
    await expectLater(
      ShizukuInstaller(settings).installApk(
        ['/tmp/base.apk'],
        appId: 'com.example.app',
        installOptions: {
          'installerPackageName': 'com.sec.android.app.samsungapps',
        },
      ),
      throwsA(isA<ObtainiumError>()),
    );
    expect(fake.installs, isEmpty);
  });

  test(
    'Samsung installation cannot fall back to Dhizuku in auto mode',
    () async {
      final installer = ShizukuInstaller(settings);
      await installer.installApk(
        ['/tmp/base.apk'],
        appId: 'com.example.app',
        installOptions: {
          'installerPackageName': 'com.sec.android.app.samsungapps',
        },
      );
      expect(fake.mode, 'shizuku');
      await installer.installApk(
        ['/tmp/base.apk'],
        appId: 'com.example.app',
        installOptions: {'installerPackageName': 'com.android.vending'},
      );
      expect(fake.mode, 'auto');
    },
  );

  group('while the plugin is still busy with an install (#3369)', () {
    late _BusyShizukuPlatform busy;

    setUp(() {
      busy = _BusyShizukuPlatform();
      ShizukuApkInstallerPlatform.instance = busy;
    });

    Future<InstallResult> install(String name) => ShizukuInstaller(
      settings,
    ).installApk(['/tmp/$name.apk'], appId: 'com.example.$name');

    test('the next app waits for its result', () async {
      final first = install('first');
      await pumpEventQueue();
      final second = ShizukuInstaller(
        settings,
      ).ensurePermission().then((_) => install('second'));
      await pumpEventQueue();
      expect(busy.installs, ['file:///tmp/first.apk']);

      busy.finish(0);
      expect((await first).isSuccess, isTrue);
      await pumpEventQueue();
      expect(busy.installs.last, 'file:///tmp/second.apk');
      busy.finish(0);
      expect((await second).isSuccess, isTrue);
      expect(busy.cancelled, 0);
    });

    test('a failed install does not hold up the next one', () async {
      final first = install('first');
      await pumpEventQueue();
      final second = install('second');
      busy.finish(4);
      expect((await first).errorCode, 4);
      await pumpEventQueue();
      busy.finish(0);
      expect((await second).isSuccess, isTrue);
      expect(busy.cancelled, 0);
    });

    test('a result that never arrives only delays the next apps', () async {
      final timeout = ShizukuInstaller.pluginBusyTimeout;
      addTearDown(() => ShizukuInstaller.pluginBusyTimeout = timeout);
      ShizukuInstaller.pluginBusyTimeout = const Duration(milliseconds: 300);

      unawaited(install('lost'));
      final second = install('second');
      final third = install('third');
      await pumpEventQueue();
      expect(busy.installs, ['file:///tmp/lost.apk']);

      while (busy.installs.length < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await pumpEventQueue();
      expect(busy.installs.skip(1), ['file:///tmp/second.apk']);
      busy.finish(0);
      expect((await second).isSuccess, isTrue);
      await pumpEventQueue();
      expect(busy.installs.last, 'file:///tmp/third.apk');
      busy.finish(0);
      expect((await third).isSuccess, isTrue);
      expect(busy.cancelled, 1, reason: 'only the lost install is cancelled');
    });
  });
}
