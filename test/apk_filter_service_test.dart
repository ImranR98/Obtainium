import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/services/apk_filter_service.dart';

void main() {
  final service = ApkFilterService();

  MapEntry<String, String> apk(String name) =>
      MapEntry(name, 'https://example.com/$name');

  test(
    'sorts APK variants by preferred ABI, including named architecture tokens',
    () {
      final sorted = service.sortApksByArch(
        [
          const MapEntry('dict-32bit.apk', '32bit'),
          const MapEntry('dict-arm64-v8a.apk', 'arm64'),
        ],
        ['arm64-v8a', 'armeabi-v7a'],
      );

      expect(sorted.map((entry) => entry.value), ['arm64', '32bit']);
    },
  );

  test('keeps universal APKs alongside the ABI-specific match', () async {
    final filtered = await service.filterApksByArch(
      [
        apk('app-arm64-v8a.apk'),
        apk('app-armeabi-v7a.apk'),
        apk('app-universal.apk'),
      ],
      ['arm64-v8a'],
    );

    expect(filtered.map((e) => e.key), [
      'app-universal.apk',
      'app-arm64-v8a.apk',
    ]);
  });

  test('puts universal first so the ABI match stays the default', () async {
    final filtered = await service.filterApksByArch(
      [apk('app-universal.apk'), apk('app-arm64-v8a.apk')],
      ['arm64-v8a'],
    );

    expect(filtered.last.key, 'app-arm64-v8a.apk');
  });

  test('does not duplicate universal entries', () async {
    final filtered = await service.filterApksByArch(
      [apk('app-universal-arm64-v8a.apk'), apk('app-universal.apk')],
      ['arm64-v8a'],
    );

    expect(filtered.map((e) => e.key).toSet(), {
      'app-universal-arm64-v8a.apk',
      'app-universal.apk',
    });
    expect(filtered.length, 2);
  });

  test('leaves the list alone when no ABI matches', () async {
    final urls = [apk('app-universal.apk'), apk('app-x86.apk')];
    final filtered = await service.filterApksByArch(urls, ['arm64-v8a']);
    expect(filtered, urls);
  });

  test('prefers the ABI-specific APK over a saved universal choice', () async {
    final filtered = await service.filterApksByArch(
      [apk('app-universal.apk'), apk('app-arm64-v8a.apk')],
      ['arm64-v8a'],
    );

    expect(
      service.preferredApkIndexForArchFilter(filtered, 0, ['arm64-v8a']),
      1,
    );
  });

  test('keeps an ABI-specific saved choice', () async {
    final filtered = await service.filterApksByArch(
      [apk('app-universal.apk'), apk('app-arm64-v8a.apk')],
      ['arm64-v8a'],
    );

    expect(
      service.preferredApkIndexForArchFilter(filtered, 1, ['arm64-v8a']),
      1,
    );
  });

  test('keeps universal when no ABI-specific APK is available', () async {
    final filtered = await service.filterApksByArch(
      [apk('app-universal.apk')],
      ['arm64-v8a'],
    );

    expect(
      service.preferredApkIndexForArchFilter(filtered, 0, ['arm64-v8a']),
      0,
    );
  });

  test('ignores "universal" in the app name of ABI-specific APKs', () async {
    final filtered = await service.filterApksByArch(
      [
        apk('universal-patch-manager-v2.0.0-arm64-v8a.apk'),
        apk('universal-patch-manager-v2.0.0-armeabi-v7a.apk'),
        apk('universal-patch-manager-v2.0.0-x86.apk'),
        apk('universal-patch-manager-v2.0.0-x86_64.apk'),
      ],
      ['arm64-v8a'],
    );

    expect(filtered.map((e) => e.key), [
      'universal-patch-manager-v2.0.0-arm64-v8a.apk',
    ]);
  });

  test(
    'keeps the real universal APK when the app name has "universal"',
    () async {
      final filtered = await service.filterApksByArch(
        [
          apk('universal-patch-manager-v2.0.0-arm64-v8a.apk'),
          apk('universal-patch-manager-v2.0.0-armeabi-v7a.apk'),
          apk('universal-patch-manager-v2.0.0-universal.apk'),
        ],
        ['arm64-v8a'],
      );

      expect(filtered.map((e) => e.key), [
        'universal-patch-manager-v2.0.0-universal.apk',
        'universal-patch-manager-v2.0.0-arm64-v8a.apk',
      ]);
    },
  );
}
