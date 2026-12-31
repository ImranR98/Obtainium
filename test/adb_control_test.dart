import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/services/adb_control.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(List<App> apps)
    : apps = {for (final a in apps) a.id: AppInMemory(a, null, null, null)};

  @override
  final SettingsProvider settingsProvider = SettingsProvider();

  @override
  Map<String, AppInMemory> apps;

  @override
  Completer<List<App>>? updateCheckCompleter;

  @override
  bool isBg = true;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

App _app(String id, {String? installed = '1.0', String latest = '1.0'}) => App(
  id: id,
  url: 'https://github.com/example/$id',
  author: 'Author',
  name: id.split('.').last,
  installedVersion: installed,
  latestVersion: latest,
  apkUrls: const [MapEntry('a.apk', 'https://example.com/a.apk')],
  preferredApkIndex: 0,
  additionalSettings: const {'github-creds': 'secret', 'trackOnly': false},
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeAppsProvider apps;

  Future<Map<String, dynamic>> run(
    String command, [
    Map<String, String> params = const {},
    String? input,
  ]) async {
    final answer = await runAdbCommand(
      command,
      apps,
      AdbRequest(params, input: input, onProgress: (_) {}),
    );
    // As it goes over the wire.
    return jsonDecode(jsonEncode(answer)) as Map<String, dynamic>;
  }

  Future<Object?> errorCode(
    String command, [
    Map<String, String> params = const {},
  ]) async {
    final answer = await run(command, params);
    expect(answer['ok'], isFalse);
    return (answer['error'] as Map)['code'];
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    apps = _FakeAppsProvider([
      _app('org.example.zebra', latest: '2.0'),
      _app('org.example.ant'),
      _app('org.example.new', installed: null),
    ]);
    apps.settingsProvider.prefs = await SharedPreferences.getInstance();
  });

  test('help describes every command and its parameters', () async {
    final result = (await run('help'))['result'] as Map;
    expect((result['commands'] as Map).keys, adbCommands.keys);
  });

  test('list is sorted by name and tells which apps have an update', () async {
    final list = (await run('list'))['result'] as List;
    expect(list.map((a) => (a as Map)['name']), ['ant', 'new', 'zebra']);
    expect(list.map((a) => (a as Map)['update']), [false, false, true]);
  });

  test('list can be narrowed down', () async {
    final updates = (await run('list', {'updates': 'true'}))['result'] as List;
    expect((updates.single as Map)['id'], 'org.example.zebra');
    final some =
        (await run('list', {
              'id': 'org.example.new, org.example.ant',
            }))['result']
            as List;
    expect(some.map((a) => (a as Map)['name']), ['new', 'ant']);
  });

  test('status', () async {
    apps.apps['org.example.ant']!.downloadProgress = 10;
    expect((await run('status'))['result'], {
      'apps': 3,
      'updates': ['org.example.zebra'],
      'checking': false,
      'installing': ['org.example.ant'],
    });
  });

  test('mistakes are errors instead of being ignored', () async {
    expect(await errorCode('nope'), 'UNKNOWN_COMMAND');
    expect(await errorCode('list', {'updates': 'yes'}), 'BAD_REQUEST');
    expect(await errorCode('list', {'ids': 'org.example.ant'}), 'BAD_REQUEST');
    expect(await errorCode('list', {'id': 'org.example.gone'}), 'NOT_FOUND');
    expect(await errorCode('import'), 'BAD_REQUEST');
    expect(await errorCode('add'), 'BAD_REQUEST');
    for (final command in ['remove', 'download', 'installed']) {
      expect(await errorCode(command), 'BAD_REQUEST', reason: command);
      expect(await errorCode(command, {'id': ''}), 'BAD_REQUEST');
    }
  });

  test('an export contains no tokens', () async {
    final answer = await run('export', {'id': 'org.example.ant'});
    expect(jsonEncode(answer), isNot(contains('secret')));
    final exported = (answer['result'] as Map)['apps'] as List;
    expect((exported.single as Map)['id'], 'org.example.ant');
  });

  test('error codes of Obtainium are passed on', () {
    expect(AdbError.from(NoAPKError()).code, NoAPKError().code);
    expect(AdbError.from(StateError('x')).code, 'UNEXPECTED');
  });

  test('errors contain no tokens', () {
    final error = NoAPKError()
      ..url = 'https://gitlab.com/a/b?x=1&private_token=secret&y=2';
    expect(AdbError.from(error).message, contains('private_token=***&y=2'));
  });

  test('cancelling stops work that starts afterwards too', () {
    var stopped = 0;
    AdbRequest(const {}, onProgress: (_) {})
      ..cancel()
      ..onCancel = () => stopped++;
    expect(stopped, 1);
    AdbRequest(const {}, onProgress: (_) {})
      ..onCancel = (() => stopped++)
      ..cancel();
    expect(stopped, 2);
  });

  test(
    'commands run once the apps are loaded and are answered by id',
    () async {
      const channel = MethodChannel('dev.imranr.obtainium/adb');
      final messenger = binding.defaultBinaryMessenger;
      final sent = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        sent.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      Future<void> call(int id, String command) =>
          messenger.handlePlatformMessage(
            channel.name,
            channel.codec.encodeMethodCall(
              MethodCall('run', {
                'id': id,
                'command': command,
                'params': <String, String>{},
                'input': null,
              }),
            ),
            (_) {},
          );

      final loaded = Completer<AppsProvider>();
      await AdbControl(loaded.future).listen();
      expect(sent.single.method, 'ready');
      await call(7, 'status');
      await call(8, 'nope');
      expect(sent, hasLength(1));
      // Loading the apps from disk is not what is tested here.
      apps.updateCheckCompleter = Completer();
      loaded.complete(apps);
      await pumpEventQueue();
      final answers = {
        for (final c in sent.skip(1))
          (c.arguments as Map)['id']:
              (jsonDecode((c.arguments as Map)['line'] as String) as Map)['ok'],
      };
      expect(answers, {7: true, 8: false});
    },
  );

  test('a failure to load is reported to the shell', () async {
    const channel = MethodChannel('dev.imranr.obtainium/adb');
    final messenger = binding.defaultBinaryMessenger;
    final lines = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'done') {
        lines.add((call.arguments as Map)['line'] as String);
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await AdbControl(Future.error(StateError('broken'))).listen();
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(
        const MethodCall('run', {
          'id': 1,
          'command': 'list',
          'params': <String, String>{},
          'input': null,
        }),
      ),
      (_) {},
    );
    await pumpEventQueue();
    expect(jsonDecode(lines.single), containsPair('ok', false));
  });
}
