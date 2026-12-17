import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/app_sources/codeberg.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/custom_errors.dart';

void main() {
  group('Codeberg.searchUriFor', () {
    test('defaults to codeberg.org', () {
      expect(Codeberg.searchUriFor(null).origin, 'https://codeberg.org');
      expect(Codeberg.searchUriFor('').origin, 'https://codeberg.org');
      expect(Codeberg.searchUriFor('   ').origin, 'https://codeberg.org');
    });

    test('accepts scheme-less hosts', () {
      expect(
        Codeberg.searchUriFor('git.example.com').origin,
        'https://git.example.com',
      );
    });

    test('keeps schemes and ports and strips paths', () {
      expect(
        Codeberg.searchUriFor('https://git.example.com/user/repo').origin,
        'https://git.example.com',
      );
      expect(
        Codeberg.searchUriFor('http://localhost:3000/user/repo').origin,
        'http://localhost:3000',
      );
    });

    test('honors a fallback host', () {
      expect(
        Codeberg.searchUriFor(null, fallbackHost: 'forgejo.example').origin,
        'https://forgejo.example',
      );
    });

    test('rejects unusable input', () {
      expect(
        () => Codeberg.searchUriFor('https://'),
        throwsA(isA<ObtainiumError>()),
      );
    });
  });

  group('Codeberg.standardizeUrl', () {
    test('normalizes an overridden Gitea host to the repo root', () {
      final source = Codeberg()
        ..hosts = ['gitea.com']
        ..hostChanged = true;
      expect(
        source.standardizeUrl('https://gitea.com/gitea/runner/releases'),
        'https://gitea.com/gitea/runner',
      );
      expect(
        source.standardizeUrl('https://gitea.com/gitea/runner/'),
        'https://gitea.com/gitea/runner',
      );
    });

    test('normalizes an overridden Forgejo host', () {
      final source = Codeberg()
        ..hosts = ['git.ptr.moe']
        ..hostChanged = true;
      expect(
        source.standardizeUrl(
          'https://git.ptr.moe/baalajimaestro/NewPipe/releases/',
        ),
        'https://git.ptr.moe/baalajimaestro/NewPipe',
      );
    });

    final customHostUrls = {
      'http://192.0.2.10:3000/user/repo': 'http://192.0.2.10:3000/user/repo',
      'http://192.0.2.10:3000/user/repo/releases':
          'http://192.0.2.10:3000/user/repo',
      'https://git.example.com:8443/user/repo':
          'https://git.example.com:8443/user/repo',
      'https://git.example.com/user/repo/releases':
          'https://git.example.com/user/repo',
    };
    for (final entry in customHostUrls.entries) {
      test('normalizes custom host URL ${entry.key}', () {
        final source = Codeberg()
          ..hosts = [Uri.parse(entry.key).host]
          ..hostChanged = true;
        expect(source.standardizeUrl(entry.key), entry.value);
      });
    }

    test('keeps the default codeberg.org behavior', () {
      expect(
        Codeberg().standardizeUrl(
          'https://codeberg.org/forgejo/forgejo/releases',
        ),
        'https://codeberg.org/forgejo/forgejo',
      );
    });
  });

  test('Codeberg exposes release-title and release-date version modes', () {
    final items = Codeberg().combinedAppSpecificSettingFormItems
        .expand((row) => row)
        .toList();
    final sourcePicker =
        items.singleWhere((e) => e.key == versionSourceSetting)
            as GeneratedFormDropdown;
    final optionKeys = sourcePicker.opts!.map((e) => e.key).toList();
    expect(optionKeys, containsAll(['source', 'releaseTitle', 'releaseDate']));
  });
}
