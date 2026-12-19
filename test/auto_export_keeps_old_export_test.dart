import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.settingsProvider);

  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> apps = {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _safChannel = MethodChannel(
  'io.alexrintt.plugins/sharedstorage/documentfile',
);
const _safEvents = EventChannel(
  'io.alexrintt.plugins/sharedstorage/event/documentfile',
);
const _bridgeChannel = MethodChannel('dev.imranr.obtainium/document_tree');

const _treeUri = 'content://tree/primary%3ABackups';
const _oldAuto = 'obtainium-export-2026-12-01T10-00-00.000-auto.json';
const _manual = 'obtainium-export-2026-11-01T10-00-00.000.json';

/// A folder that behaves like Android storage: creating a file whose name is
/// taken gives "name (1).json" instead of overwriting.
class _Folder {
  _Folder(this.uriOf);

  final String Function(String name) uriOf;
  final files = <String, ({String name, String content})>{};
  bool failWrites = false;
  bool createReturnsNull = false;
  bool failRenames = false;

  /// Runs once, just before the next write lands.
  void Function()? beforeWrite;

  String uniqueName(String name) {
    final names = files.values.map((f) => f.name).toSet();
    if (!names.contains(name)) return name;
    final base = name.substring(0, name.length - '.json'.length);
    var i = 1;
    while (names.contains('$base ($i).json')) {
      i++;
    }
    return '$base ($i).json';
  }

  String add(String name, String content) {
    final uri = uriOf(name);
    files[uri] = (name: name, content: content);
    return uri;
  }

  List<String> get names => files.values.map((f) => f.name).toList()..sort();

  String contentOf(String name) =>
      files.values.firstWhere((f) => f.name == name).content;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_safChannel, null);
    messenger.setMockMethodCallHandler(MethodChannel(_safEvents.name), null);
    messenger.setMockMethodCallHandler(_bridgeChannel, null);
  });

  Future<AppsProvider> appsProvider(Map<String, Object> prefs) async {
    SharedPreferences.setMockInitialValues({
      'autoExportOnChanges': true,
      ...prefs,
    });
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    return _FakeAppsProvider(settings);
  }

  /// Serves [folder] as the picked SAF export directory. Like the real
  /// provider, a listed file's URI ends in its document ID
  /// ("primary:Backups/<name>"), and its display name is only sent when that
  /// column is requested.
  _Folder mockSafFolder() {
    final folder = _Folder(
      (name) =>
          '$_treeUri/document/${Uri.encodeComponent('primary:Backups/$name')}',
    );
    messenger.setMockMethodCallHandler(_safChannel, (call) async {
      final args = call.arguments as Map;
      switch (call.method) {
        case 'canRead':
        case 'canWrite':
          return true;
        case 'createFile':
          if (folder.failWrites) {
            throw PlatformException(code: 'WRITE_FAILED');
          }
          if (folder.createReturnsNull) return null;
          final name = folder.uniqueName(args['displayName'] as String);
          final content = utf8.decode(args['content'] as Uint8List);
          return {'uri': folder.add(name, content), 'name': name};
        case 'delete':
          return folder.files.remove(args['uri']) != null;
        case 'renameTo':
          final file = folder.files.remove(args['uri']);
          if (file == null) return null;
          if (folder.failRenames) {
            folder.files[args['uri'] as String] = file;
            return null;
          }
          // Like local storage, a taken name gets a free "name (N).json".
          final name = folder.uniqueName(args['displayName'] as String);
          return {'uri': folder.add(name, file.content), 'name': name};
      }
      return null;
    });
    // MockStreamHandler closes its stream for good after one listing, and an
    // export lists the folder each time, so the listing is sent by hand.
    Future<void> send(Object? event) => messenger.handlePlatformMessage(
      _safEvents.name,
      event == null ? null : _safEvents.codec.encodeSuccessEnvelope(event),
      (_) {},
    );
    messenger.setMockMethodCallHandler(MethodChannel(_safEvents.name), (
      call,
    ) async {
      if (call.method != 'listen') return null;
      final args = call.arguments as Map;
      expect(args['event'], 'listFiles');
      final withNames = (args['columns'] as List).any(
        (c) => '$c'.contains('DISPLAY_NAME'),
      );
      for (final e in folder.files.entries.toList()) {
        await send({'uri': e.key, if (withNames) 'name': e.value.name});
      }
      await send(null);
      return null;
    });
    return folder;
  }

  /// Serves [folder] as `Downloads/Obtainium/` through the MediaStore bridge.
  _Folder mockDownloadsFolder() {
    var nextId = 0;
    final folder = _Folder(
      (_) => 'content://media/external/downloads/${nextId++}',
    );
    messenger.setMockMethodCallHandler(_bridgeChannel, (call) async {
      final args = call.arguments as Map?;
      switch (call.method) {
        case 'listDownloadsExports':
          return [
            for (final e in folder.files.entries)
              {'uri': e.key, 'name': e.value.name, 'date': 0},
          ];
        case 'exportToDownloads':
          if (folder.failWrites) {
            throw PlatformException(code: 'WRITE_FAILED');
          }
          folder.beforeWrite?.call();
          folder.beforeWrite = null;
          final name = folder.uniqueName(args!['name'] as String);
          folder.add(name, utf8.decode(args['bytes'] as Uint8List));
          return 'Download/Obtainium/$name';
        case 'deleteDownloadsExport':
          folder.files.remove(args!['uri']);
          return null;
      }
      return null;
    });
    return folder;
  }

  /// Runs an export (automatic unless [isAuto] is false) and returns the
  /// error it threw, if any.
  Future<Object?> autoExport(
    AppsProvider provider, {
    bool isAuto = true,
  }) async {
    try {
      await provider.export(isAuto: isAuto);
      return null;
    } catch (e) {
      return e;
    }
  }

  bool isNewExport(String content) =>
      (jsonDecode(content) as Map).containsKey('apps');

  group('SAF export folder', () {
    test('a failed auto-export keeps the previous one', () async {
      final folder = mockSafFolder();
      folder.add(_oldAuto, 'old');
      folder.failWrites = true;
      final provider = await appsProvider({'exportDir': _treeUri});

      expect(await autoExport(provider), isA<PlatformException>());

      expect(folder.names, [_oldAuto]);
    });

    test('a new auto-export replaces the old ones only', () async {
      final folder = mockSafFolder();
      folder.add(_oldAuto, 'old');
      folder.add(_manual, 'manual');
      final provider = await appsProvider({'exportDir': _treeUri});

      expect(await autoExport(provider), isNull);

      expect(folder.names, hasLength(2));
      expect(folder.names, contains(_manual));
      final newName = folder.names.firstWhere((n) => n != _manual);
      expect(newName, endsWith('-auto.json'));
      expect(newName, isNot(_oldAuto));
      expect(isNewExport(folder.contentOf(newName)), isTrue);
    });

    test('a fixed auto-export name is replaced in place', () async {
      final folder = mockSafFolder();
      folder.add('backup.json', 'old');
      final provider = await appsProvider({
        'exportDir': _treeUri,
        'autoExportFileName': 'backup',
      });

      expect(await autoExport(provider), isNull);
      expect(await autoExport(provider), isNull);

      expect(folder.names, ['backup.json']);
      expect(isNewExport(folder.contentOf('backup.json')), isTrue);
    });

    test('a failed auto-export keeps the fixed-name file', () async {
      final folder = mockSafFolder();
      folder.add('backup.json', 'old');
      folder.failWrites = true;
      final provider = await appsProvider({
        'exportDir': _treeUri,
        'autoExportFileName': 'backup',
      });

      expect(await autoExport(provider), isA<PlatformException>());

      expect(folder.names, ['backup.json']);
      expect(folder.contentOf('backup.json'), 'old');
    });

    test('a write that returns nothing keeps the previous one', () async {
      final folder = mockSafFolder();
      folder.add(_oldAuto, 'old');
      folder.createReturnsNull = true;
      final provider = await appsProvider({'exportDir': _treeUri});

      expect(await autoExport(provider), isA<ObtainiumError>());

      expect(folder.names, [_oldAuto]);
    });

    test(
      'a failed rename keeps the export and the next one fixes the name',
      () async {
        final folder = mockSafFolder();
        folder.add('backup.json', 'old');
        folder.failRenames = true;
        final provider = await appsProvider({
          'exportDir': _treeUri,
          'autoExportFileName': 'backup',
        });

        expect(await autoExport(provider), isNull);
        expect(folder.names, ['backup (1).json']);
        expect(isNewExport(folder.contentOf('backup (1).json')), isTrue);

        expect(await autoExport(provider), isNull);
        expect(folder.names, ['backup.json']);
      },
    );

    test('leftover copies of the fixed name are cleaned up', () async {
      final folder = mockSafFolder();
      for (final name in [
        'backup.json',
        'backup (1).json',
        'backup (2).json',
        'backup-notes.json',
        _manual,
      ]) {
        folder.add(name, 'old');
      }
      final provider = await appsProvider({
        'exportDir': _treeUri,
        'autoExportFileName': 'backup',
      });

      expect(await autoExport(provider), isNull);

      expect(folder.names, ['backup-notes.json', 'backup.json', _manual]);
      expect(isNewExport(folder.contentOf('backup.json')), isTrue);
    });

    test('a manual export with a fixed name set deletes nothing', () async {
      final folder = mockSafFolder();
      folder.add('backup.json', 'old');
      folder.add(_oldAuto, 'old');
      final provider = await appsProvider({
        'exportDir': _treeUri,
        'autoExportFileName': 'backup',
      });

      expect(await autoExport(provider, isAuto: false), isNull);

      expect(folder.names, hasLength(3));
      expect(folder.names, containsAll(['backup.json', _oldAuto]));
    });
  });

  group('Downloads export folder', () {
    test('a failed auto-export keeps the previous one', () async {
      final folder = mockDownloadsFolder();
      folder.add(_oldAuto, 'old');
      folder.failWrites = true;
      final provider = await appsProvider({'exportDir': kDownloadsExportDir});

      expect(await autoExport(provider), isA<PlatformException>());

      expect(folder.names, [_oldAuto]);
    });

    test('a new auto-export replaces the old ones only', () async {
      final folder = mockDownloadsFolder();
      folder.add(_oldAuto, 'old');
      folder.add(_manual, 'manual');
      final provider = await appsProvider({'exportDir': kDownloadsExportDir});

      expect(await autoExport(provider), isNull);

      expect(folder.names, hasLength(2));
      expect(folder.names, contains(_manual));
      expect(folder.names.firstWhere((n) => n != _manual), isNot(_oldAuto));
    });

    test('a fixed auto-export name is replaced in place', () async {
      final folder = mockDownloadsFolder();
      folder.add('backup.json', 'old');
      folder.add(_manual, 'manual');
      final provider = await appsProvider({
        'exportDir': kDownloadsExportDir,
        'autoExportFileName': 'backup',
      });

      expect(await autoExport(provider), isNull);
      expect(await autoExport(provider), isNull);

      expect(folder.names, ['backup.json', _manual]);
      expect(isNewExport(folder.contentOf('backup.json')), isTrue);
    });
    test(
      'a manual export with a similar name made meanwhile survives',
      () async {
        final folder = mockDownloadsFolder();
        folder.add('obtainium-export.json', 'old');
        folder.beforeWrite = () => folder.add(_manual, 'manual');
        final provider = await appsProvider({
          'exportDir': kDownloadsExportDir,
          'autoExportFileName': 'obtainium-export',
        });

        expect(await autoExport(provider), isNull);

        expect(folder.names, [_manual, 'obtainium-export.json']);
        expect(isNewExport(folder.contentOf('obtainium-export.json')), isTrue);
      },
    );

    test('leftover copies of the fixed name are cleaned up', () async {
      final folder = mockDownloadsFolder();
      for (final name in [
        'backup.json',
        'backup (1).json',
        'backup (2).json',
        _manual,
      ]) {
        folder.add(name, 'old');
      }
      final provider = await appsProvider({
        'exportDir': kDownloadsExportDir,
        'autoExportFileName': 'backup',
      });

      expect(await autoExport(provider), isNull);

      expect(folder.names, ['backup.json', _manual]);
      expect(isNewExport(folder.contentOf('backup.json')), isTrue);
    });
  });
}
