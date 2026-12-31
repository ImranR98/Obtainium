import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/pages/import_export.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/services/app_list_subscriptions.dart';
import 'package:obtainium/services/http_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _listUrl = 'https://example.com/apps.json';
const _otherListUrl = 'https://example.org/apps.json';

Map<String, dynamic> _entry({
  String id = 'com.example.app',
  String url = 'https://github.com/fork/app',
  String name = 'App',
  Map<String, dynamic> settings = const {},
}) => {
  'id': id,
  'url': url,
  'author': 'Author',
  'name': name,
  'additionalSettings': jsonEncode(settings),
};

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider);

  @override
  final SettingsProvider settingsProvider;

  /// Runs once the lists are fetched, before they are applied.
  Future<void> Function()? onFetched;

  @override
  bool get isBg => false;

  @override
  Future<void> get ready async => await onFetched?.call();

  @override
  DateTime? appsReadAt;

  @override
  Completer<List<App>>? updateCheckCompleter;

  @override
  Map<String, AppInMemory> apps = {};

  @override
  Future<void> waitForAppsToLoad() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

String _list(List<Map<String, dynamic>> entries) => jsonEncode(entries);

/// Runs one sync of [lists] (JSON by URL, null if unreachable), updating
/// [local] the way [AppsProvider] does. Returns the new subscription state.
List<AppListSubscription> _sync(
  List<AppListSubscription> subscriptions,
  Map<String, String?> lists,
  Map<String, App> local, {
  String? installed,
}) {
  final plan = planSubscriptionSync(
    subscriptions,
    {
      for (final e in lists.entries)
        if (e.value != null) e.key: parseAppList(e.value!),
    },
    {
      for (final e in lists.entries)
        if (e.value == null) e.key: 'unreachable',
    },
    local,
  );
  for (final entry in plan.changed) {
    local[entry.id] = applySubscribedApp(
      entry,
      current: local[entry.id],
      deviceInstalledVersion: installed,
    );
  }
  // Round trip, as the state is stored between syncs.
  return [
    for (final s in plan.subscriptions)
      AppListSubscription.fromJson(
        s.url,
        jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>,
      ),
  ];
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const subscription = [AppListSubscription(url: _listUrl)];

  group('parseAppList', () {
    test('accepts all export formats', () {
      final apps = [_entry()];
      for (final list in [
        {'schemaVersion': 2, 'apps': apps},
        {'apps': apps},
        apps,
      ]) {
        final entries = parseAppList(jsonEncode(list));
        expect(entries.single.app.id, 'com.example.app');
        expect(entries.single.app.url, 'https://github.com/fork/app');
      }
    });

    test('rejects anything that is not an app list', () {
      for (final list in ['<html></html>', '{}', '"apps"']) {
        expect(() => parseAppList(list), throwsA(isA<ObtainiumError>()));
      }
      expect(
        () => parseAppList('{"schemaVersion": 99, "apps": []}'),
        throwsFormatException,
      );
    });

    test('skips invalid entries and keeps the others', () {
      final entries = parseAppList(
        jsonEncode([
          _entry(id: '../evil'),
          {'id': 'com.example.incomplete'},
          'not an app',
          _entry(id: 'com.example.unsupported', url: 'not a URL'),
          _entry(),
        ]),
      );
      expect(entries.map((e) => e.app.id), ['com.example.app']);
    });

    test('drops credentials and state recorded by checks', () {
      final app = parseAppList(
        _list([
          _entry(
            settings: {
              'github-creds': 'secret',
              '_latestVersionIsPseudo': true,
              'apkFilterRegEx': 'arm64',
            },
          ),
        ]),
      ).single.app;
      expect(app.additionalSettings, isNot(contains('github-creds')));
      expect(app.additionalSettings, isNot(contains('_latestVersionIsPseudo')));
      expect(app.additionalSettings['apkFilterRegEx'], 'arm64');
    });
  });

  group('sync', () {
    test('adds a new app without the device state of the publisher', () {
      final local = <String, App>{};
      _sync(subscription, {
        _listUrl: _list([
          {
            ..._entry(),
            'installedVersion': '9.0',
            'latestVersion': '9.1',
            'apkUrls': '[["app.apk", "https://example.com/stale.apk"]]',
            'pinned': true,
            'categories': ['Theirs'],
          },
        ]),
      }, local);
      final app = local['com.example.app']!;
      expect(app.installedVersion, isNull);
      expect(app.latestVersion, isNot('9.1'));
      expect(app.apkUrls.single.value, 'placeholder');
      expect(app.pinned, isFalse);
      expect(app.categories, isEmpty);
    });

    test('switches the source and keeps device-local state', () {
      final local = <String, App>{};
      var state = _sync(subscription, {
        _listUrl: _list([_entry()]),
      }, local);
      local['com.example.app'] = local['com.example.app']!.copyWith(
        installedVersion: '1.0',
        latestVersion: '2.0-fork',
        apkUrls: const [MapEntry('fork.apk', 'https://example.com/fork.apk')],
        lastUpdateCheck: DateTime(2026),
        pendingRepoRenameUrl: 'https://github.com/renamed/app',
        pinned: true,
        categories: ['Mine'],
      );

      state = _sync(
        state,
        {
          _listUrl: _list([_entry(url: 'https://github.com/upstream/app')]),
        },
        local,
        installed: '1.0',
      );

      final app = local['com.example.app']!;
      expect(app.url, 'https://github.com/upstream/app');
      expect(app.installedVersion, '1.0');
      expect(app.pinned, isTrue);
      expect(app.categories, ['Mine']);
      // Nothing found at the old source is offered as an update.
      expect(app.latestVersion, '1.0');
      expect(app.apkUrls, isEmpty);
      expect(app.lastUpdateCheck, isNull);
      expect(app.hasPendingRepoRename, isFalse);
    });

    test('keeps a tracked version that matches the installed one', () {
      const settings = {'versionDetection': true};
      for (final (tracked, device, expected) in [
        ('2.5.1.6+patches.1.25.0', '2.5.1.6', '2.5.1.6+patches.1.25.0'),
        ('2.5.1.6+patches.1.25.0', '2.5.1.7', '2.5.1.7'),
        ('2.5.1.6+patches.1.25.0', null, '2.5.1.6+patches.1.25.0'),
      ]) {
        final entry = parseAppList(_list([_entry(settings: settings)])).single;
        final app = applySubscribedApp(
          entry.app,
          current: entry.app.copyWith(
            url: 'https://github.com/other/app',
            installedVersion: tracked,
          ),
          deviceInstalledVersion: device,
        );
        expect(app.installedVersion, expected);
        expect(app.latestVersion, expected);
      }
    });

    test('takes over an app that was already added', () {
      final local = {
        'com.example.app': const App(
          id: 'com.example.app',
          url: 'https://github.com/upstream/app',
          author: 'Author',
          name: 'App',
          latestVersion: '1.0',
          preferredApkIndex: 0,
          additionalSettings: {},
          pinned: true,
        ),
      };
      _sync(subscription, {
        _listUrl: _list([_entry()]),
      }, local);
      expect(local['com.example.app']!.url, 'https://github.com/fork/app');
      expect(local['com.example.app']!.pinned, isTrue);
    });

    test('keeps release details if only the name changed', () {
      final local = <String, App>{};
      final state = _sync(subscription, {
        _listUrl: _list([_entry()]),
      }, local);
      local['com.example.app'] = local['com.example.app']!.copyWith(
        latestVersion: '2.0',
      );
      _sync(state, {
        _listUrl: _list([_entry(name: 'Renamed')]),
      }, local);
      expect(local['com.example.app']!.name, 'Renamed');
      expect(local['com.example.app']!.latestVersion, '2.0');
    });

    test('keeps local edits until the publisher changes the entry', () {
      final local = <String, App>{};
      final list = _list([_entry()]);
      var state = _sync(subscription, {_listUrl: list}, local);
      final edited = local['com.example.app'] = local['com.example.app']!
          .copyWith(url: 'https://github.com/mine/app');

      state = _sync(state, {_listUrl: list}, local);
      expect(local['com.example.app'], same(edited));

      _sync(state, {
        _listUrl: _list([
          _entry(settings: {'includePrereleases': true}),
        ]),
      }, local);
      expect(local['com.example.app']!.url, 'https://github.com/fork/app');
      expect(
        local['com.example.app']!.settings.getBool('includePrereleases'),
        isTrue,
      );
    });

    test('keeps local credentials only for an unchanged source', () {
      final local = <String, App>{};
      var state = _sync(subscription, {
        _listUrl: _list([_entry()]),
      }, local);
      local['com.example.app'] = local['com.example.app']!.copyWith(
        additionalSettings: {
          ...local['com.example.app']!.additionalSettings,
          'github-creds': 'mine',
        },
      );
      state = _sync(state, {
        _listUrl: _list([
          _entry(settings: {'includePrereleases': true}),
        ]),
      }, local);
      expect(
        local['com.example.app']!.additionalSettings['github-creds'],
        'mine',
      );
      _sync(state, {
        _listUrl: _list([_entry(url: 'https://github.com/upstream/app')]),
      }, local);
      expect(
        local['com.example.app']!.additionalSettings,
        isNot(contains('github-creds')),
      );
    });

    test('does not bring back a removed app until its entry changes', () {
      final local = <String, App>{};
      final list = _list([_entry()]);
      var state = _sync(subscription, {_listUrl: list}, local);
      local.clear();

      state = _sync(state, {_listUrl: list}, local);
      expect(local, isEmpty);

      _sync(state, {
        _listUrl: _list([_entry(url: 'https://github.com/upstream/app')]),
      }, local);
      expect(local, hasLength(1));
    });

    test('keeps an app the publisher dropped', () {
      final local = <String, App>{};
      final list = _list([_entry()]);
      var state = _sync(subscription, {_listUrl: list}, local);
      final edited = local['com.example.app'] = local['com.example.app']!
          .copyWith(url: 'https://github.com/mine/app');

      state = _sync(state, {_listUrl: '[]'}, local);
      expect(local['com.example.app'], same(edited));

      // Restoring the same entry is not a change either.
      _sync(state, {_listUrl: list}, local);
      expect(local['com.example.app'], same(edited));
    });

    test('an error keeps apps and state', () {
      final local = <String, App>{};
      final state = _sync(subscription, {
        _listUrl: _list([_entry()]),
      }, local);
      final before = Map.of(local);

      final failed = _sync(state, {_listUrl: null}, local);

      expect(local, before);
      expect(failed.single.applied, state.single.applied);
      expect(failed.single.lastSync, state.single.lastSync);
      expect(failed.single.lastError, 'unreachable');
    });

    test('the first of two lists with the same app wins', () {
      const subscriptions = [
        AppListSubscription(url: _listUrl),
        AppListSubscription(url: _otherListUrl),
      ];
      final first = _list([_entry()]);
      final second = _list([_entry(url: 'https://github.com/other/app')]);
      final local = <String, App>{};
      String? url() => local['com.example.app']?.url;

      var state = _sync(subscriptions, {
        _listUrl: first,
        _otherListUrl: second,
      }, local);
      expect(url(), 'https://github.com/fork/app');

      // The second does not take over while the first is unreachable...
      state = _sync(state, {_listUrl: null, _otherListUrl: second}, local);
      expect(url(), 'https://github.com/fork/app');

      // ...but does once the first drops the app.
      state = _sync(state, {_listUrl: '[]', _otherListUrl: second}, local);
      expect(url(), 'https://github.com/other/app');

      // A removed app stays removed when the first list takes it back.
      local.clear();
      _sync(state, {_listUrl: first, _otherListUrl: second}, local);
      expect(local, isEmpty);
    });
  });

  test('resolveAppListUrl maps GitHub file pages and requires HTTPS', () {
    const raw = 'https://raw.githubusercontent.com/owner/repo/main/dir/a.json';
    for (final url in [
      'https://github.com/owner/repo/blob/main/dir/a.json',
      'https://github.com/owner/repo/raw/main/dir/a.json?raw=true#L1',
      raw,
    ]) {
      expect(resolveAppListUrl(url).toString(), raw);
    }
    expect(resolveAppListUrl(' $_listUrl ').toString(), _listUrl);
    for (final url in ['http://example.com/apps.json', 'apps.json', '']) {
      expect(() => resolveAppListUrl(url), throwsA(isA<ObtainiumError>()));
    }
  });

  group('fetchAppList', () {
    final requests = <BaseRequest>[];

    HttpService serviceFor(Response Function(BaseRequest) respond) {
      requests.clear();
      return HttpService(
        clientFactory: (_) async => MockClient((request) async {
          requests.add(request);
          return respond(request);
        }),
      );
    }

    setUp(() {
      SharedPreferences.setMockInitialValues({'github-creds': 'token'});
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => Directory.systemTemp.path,
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/device_info'),
        (_) async => {
          'version': {
            'codename': 'REL',
            'incremental': '',
            'release': '17',
            'sdkInt': 37,
          },
          for (final key in [
            'board',
            'bootloader',
            'brand',
            'device',
            'display',
            'fingerprint',
            'hardware',
            'host',
            'id',
            'manufacturer',
            'model',
            'product',
            'tags',
            'type',
          ])
            key: '',
          for (final key in [
            'time',
            'freeDiskSize',
            'totalDiskSize',
            'physicalRamSize',
            'availableRamSize',
          ])
            key: 0,
          'isPhysicalDevice': false,
          'isLowRamDevice': false,
        },
      );
    });

    test('sends the token to GitHub hosts only', () async {
      final service = serviceFor((_) => Response('[]', 200));
      for (final url in [
        'https://github.com/owner/repo/blob/main/a.json',
        'https://raw.githubusercontent.com/owner/repo/main/a.json',
        'https://api.github.com/repos/owner/repo/contents/a.json',
      ]) {
        await fetchAppList(url, httpService: service);
        expect(requests.last.headers['authorization'], 'Token token');
      }
      for (final url in [
        _listUrl,
        'https://github.com.example.com/a.json',
        'https://gist.githubusercontent.com/owner/id/raw/a.json',
      ]) {
        await fetchAppList(url, httpService: service);
        expect(requests.last.headers, isNot(contains('authorization')));
      }
    });

    test('does not forward the token to another host', () async {
      final service = serviceFor(
        (request) => request.url.host == 'example.com'
            ? Response('[]', 200)
            : Response('', 302, headers: {'location': _listUrl}),
      );
      await fetchAppList(
        'https://github.com/owner/repo/releases/latest/download/a.json',
        httpService: service,
      );
      expect(requests.first.headers, contains('authorization'));
      expect(requests.last.url.host, 'example.com');
      expect(requests.last.headers, isNot(contains('authorization')));
    });

    test('retries without a token GitHub rejects', () async {
      final service = serviceFor(
        (request) => request.headers.containsKey('authorization')
            ? Response('', 401)
            : Response('[]', 200),
      );
      expect(
        await fetchAppList(
          'https://raw.githubusercontent.com/owner/repo/main/a.json',
          httpService: service,
        ),
        '[]',
      );
    });

    test('throws on an HTTP error', () {
      final service = serviceFor((_) => Response('Not found', 404));
      expect(
        fetchAppList(_listUrl, httpService: service),
        throwsA(isA<HTTPStatusError>()),
      );
    });
  });

  testWidgets('an open page shows subscriptions added and synced elsewhere', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('subscriptions');
    addTearDown(() => dir.deleteSync(recursive: true));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final apps = _FakeAppsProvider(settings);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppsProvider>.value(value: apps),
        ],
        child: const MaterialApp(home: Scaffold(body: SubscriptionSection())),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(_listUrl), findsNothing);

    // What a subscribe link does: add the URL, then record the sync.
    apps.addSubscription(_listUrl);
    await tester.pumpAndSettle();
    expect(find.text(_listUrl), findsOneWidget);

    await AppListSubscriptionStore.instance.save(const [
      AppListSubscription(url: _listUrl, lastError: 'unreachable'),
    ]);
    await tester.pumpAndSettle();
    expect(find.text('unreachable'), findsOneWidget);

    // The background isolate has its own store.
    await AppListSubscriptionStore.forTesting(() async => dir).save(const [
      AppListSubscription(url: _listUrl, lastError: 'failed in background'),
    ]);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('failed in background'), findsOneWidget);

    await apps.removeSubscription(_listUrl);
    await tester.pumpAndSettle();
    expect(find.text(_listUrl), findsNothing);

    // Nothing is left listening once the page is closed.
    await tester.pumpWidget(const SizedBox());
    apps.addSubscription(_listUrl);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  test('a subscription removed during its sync stays removed', () async {
    final dir = Directory.systemTemp.createTempSync('subscriptions');
    addTearDown(() => dir.deleteSync(recursive: true));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    // Fails without a request, which is recorded in the subscription.
    const url = 'http://example.com/apps.json';
    SharedPreferences.setMockInitialValues({
      'appListSubscriptions': [url],
    });
    final apps = _FakeAppsProvider(
      SettingsProvider()..prefs = await SharedPreferences.getInstance(),
    );
    Future<String?> error() async =>
        (await AppListSubscriptionStore.instance.load([url])).single.lastError;

    await apps.syncSubscriptions();
    expect(await error(), isNotNull);

    apps.onFetched = () => apps.removeSubscription(url);
    await apps.syncSubscriptions();
    expect(await error(), isNull);
  });

  test('the store persists state and recovers from a corrupt file', () async {
    final dir = await Directory.systemTemp.createTemp('subscriptions');
    addTearDown(() => dir.delete(recursive: true));
    final store = AppListSubscriptionStore.forTesting(() async => dir);

    Future<List<Map<String, String>>> applied() async => [
      for (final s in await store.load([_otherListUrl, _listUrl])) s.applied,
    ];

    expect(await applied(), [isEmpty, isEmpty]);
    await store.save(const [
      AppListSubscription(url: _listUrl, applied: {'com.example.app': 'hash'}),
    ]);
    await store.save(const [AppListSubscription(url: _otherListUrl)]);
    expect(await applied(), [
      isEmpty,
      {'com.example.app': 'hash'},
    ]);
    await store.remove(_listUrl);
    expect(await applied(), [isEmpty, isEmpty]);

    File('${dir.path}/app_list_subscriptions.json').writeAsStringSync('{');
    expect(await applied(), [isEmpty, isEmpty]);
  });
}
