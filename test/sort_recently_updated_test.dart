import 'package:android_package_manager/android_package_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePackageInfo extends PackageInfo {
  const _FakePackageInfo({super.lastUpdateTime})
    : super(installLocation: AndroidInstallLocation.auto);
}

AppInMemory _aim(
  String id, {
  int? updatedAt,
  String? installedVersion = '1.0.0',
  DateTime? releaseDate,
}) => AppInMemory(
  App(
    id: id,
    url: 'https://example.com/$id',
    author: 'Author',
    name: 'App $id',
    installedVersion: installedVersion,
    latestVersion: '1.0.0',
    preferredApkIndex: 0,
    additionalSettings: const {},
    releaseDate: releaseDate,
  ),
  null,
  updatedAt == null ? null : _FakePackageInfo(lastUpdateTime: updatedAt),
  null,
);

List<String> _sortedIds(
  List<AppInMemory> apps,
  SortOrderSettings order, {
  SortColumnSettings column = SortColumnSettings.recentlyUpdated,
}) => AppListBuilder.sort(apps, column, order).map((a) => a.app.id).toList();

Future<SettingsProvider> _settings(Map<String, Object> values) async {
  SharedPreferences.setMockInitialValues(values);
  return SettingsProvider()..prefs = await SharedPreferences.getInstance();
}

void main() {
  group('AppListBuilder.sort by recently updated', () {
    test('orders by the package update time in both directions', () {
      final apps = [
        _aim('middle', updatedAt: 2000),
        _aim('newest', updatedAt: 3000),
        _aim('oldest', updatedAt: 1000),
      ];

      expect(_sortedIds(apps, SortOrderSettings.descending), [
        'newest',
        'middle',
        'oldest',
      ]);
      expect(_sortedIds(apps, SortOrderSettings.ascending), [
        'oldest',
        'middle',
        'newest',
      ]);
    });

    test('keeps apps without an update time last in both directions', () {
      final apps = [
        _aim('unknown'),
        _aim('old', updatedAt: 1000),
        _aim('uninstalled', updatedAt: 9000, installedVersion: null),
        _aim('new', updatedAt: 2000),
      ];

      expect(_sortedIds(apps, SortOrderSettings.descending), [
        'new',
        'old',
        'unknown',
        'uninstalled',
      ]);
      expect(_sortedIds(apps, SortOrderSettings.ascending), [
        'old',
        'new',
        'unknown',
        'uninstalled',
      ]);
    });

    test('keeps the original order for equal update times', () {
      final apps = [
        for (final id in ['c', 'a', 'b']) _aim(id, updatedAt: 1000),
      ];

      for (final order in SortOrderSettings.values) {
        expect(_sortedIds(apps, order), ['c', 'a', 'b']);
      }
    });

    test('does not affect sorting by release date', () {
      final apps = [
        _aim('a', updatedAt: 3000, releaseDate: DateTime(2026)),
        _aim('b', updatedAt: 1000, releaseDate: DateTime(2027)),
        _aim('c', updatedAt: 2000),
      ];

      expect(
        _sortedIds(
          apps,
          SortOrderSettings.descending,
          column: SortColumnSettings.releaseDate,
        ),
        ['b', 'a', 'c'],
      );
    });
  });

  group('SettingsProvider sort column', () {
    test('keeps the stored index of each column', () {
      expect(SortColumnSettings.values, [
        SortColumnSettings.added,
        SortColumnSettings.nameAuthor,
        SortColumnSettings.authorName,
        SortColumnSettings.releaseDate,
        SortColumnSettings.recentlyUpdated,
      ]);
    });

    test(
      'recently updated starts newest first and resets on leaving',
      () async {
        final settings = await _settings({});
        expect(settings.sortOrder, SortOrderSettings.ascending);

        settings.selectSortColumn(SortColumnSettings.recentlyUpdated);
        expect(settings.sortColumn, SortColumnSettings.recentlyUpdated);
        expect(settings.sortOrder, SortOrderSettings.descending);

        settings.selectSortColumn(SortColumnSettings.nameAuthor);
        expect(settings.sortColumn, SortColumnSettings.nameAuthor);
        expect(settings.sortOrder, SortOrderSettings.ascending);
      },
    );

    test('selecting the current column keeps a manually set order', () async {
      final settings = await _settings({});
      settings.selectSortColumn(SortColumnSettings.recentlyUpdated);
      settings.sortOrder = SortOrderSettings.ascending;

      settings.selectSortColumn(SortColumnSettings.recentlyUpdated);
      expect(settings.sortOrder, SortOrderSettings.ascending);
    });

    test('switching between other columns keeps the order', () async {
      final settings = await _settings({
        'sortColumn': SortColumnSettings.releaseDate.index,
        'sortOrder': SortOrderSettings.descending.index,
      });

      settings.selectSortColumn(SortColumnSettings.nameAuthor);
      expect(settings.sortOrder, SortOrderSettings.descending);
    });
  });
}
