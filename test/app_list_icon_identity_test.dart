import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';

class _FakeAppsProvider implements AppsProvider {
  @override
  final Map<String, AppInMemory> apps;

  @override
  final Directory iconsCacheDir;

  _FakeAppsProvider(this.apps, this.iconsCacheDir);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

AppInMemory _app(String id, Uint8List icon) {
  return AppInMemory(
    App(
      id: id,
      url: 'https://example.com/$id',
      author: 'example',
      name: id,
      installedVersion: '1',
      latestVersion: '1',
      apkUrls: const [],
      preferredApkIndex: 0,
      additionalSettings: const {},
    ),
    null,
    null,
    icon,
  );
}

void main() {
  testWidgets('a list row does not keep the previous app icon while decoding', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);

    final firstBytes = Uint8List.fromList([1]);
    final secondBytes = Uint8List.fromList([2]);
    final settings = SettingsProvider();
    addTearDown(settings.dispose);
    final cacheDir = Directory.systemTemp.createTempSync('app-icon-test');
    addTearDown(() => cacheDir.deleteSync(recursive: true));
    final provider = _FakeAppsProvider({
      'app.first': _app('app.first', firstBytes),
      'app.second': _app('app.second', secondBytes),
    }, cacheDir);
    final first = Completer<ImageInfo>();
    final second = Completer<ImageInfo>();
    final cache = PaintingBinding.instance.imageCache;
    final firstKey = await ResizeImage(
      MemoryImage(firstBytes),
      width: 44,
      height: 44,
    ).obtainKey(ImageConfiguration.empty);
    final secondKey = await ResizeImage(
      MemoryImage(secondBytes),
      width: 44,
      height: 44,
    ).obtainKey(ImageConfiguration.empty);
    cache.putIfAbsent(
      firstKey,
      () => OneFrameImageStreamCompleter(first.future),
    );
    cache.putIfAbsent(
      secondKey,
      () => OneFrameImageStreamCompleter(second.future),
    );
    addTearDown(() {
      cache.evict(firstKey);
      cache.evict(secondKey);
    });

    Future<void> pumpRow(String id) => tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          home: Scaffold(
            body: AppIconWidget(
              appId: id,
              installed: false,
              appsProvider: provider,
            ),
          ),
        ),
      ),
    );
    ui.Image? renderedIcon() => tester
        .widget<RawImage>(
          find.descendant(
            of: find.byType(AppIconWidget),
            matching: find.byType(RawImage),
          ),
        )
        .image;

    ui.Image makeImage(int size) {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder);
      final picture = recorder.endRecording();
      try {
        return picture.toImageSync(size, size);
      } finally {
        picture.dispose();
      }
    }

    await pumpRow('app.first');
    first.complete(ImageInfo(image: makeImage(1)));
    await tester.pump();
    expect(renderedIcon(), isNotNull);
    expect(renderedIcon()!.width, 1);

    await pumpRow('app.second');
    expect(renderedIcon(), isNull);

    second.complete(ImageInfo(image: makeImage(2)));
    await tester.pump();
    expect(renderedIcon(), isNotNull);
    expect(renderedIcon()!.width, 2);
  });
}
