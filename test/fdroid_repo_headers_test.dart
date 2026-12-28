import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/app_sources/fdroidrepo.dart';
import 'package:obtainium/components/generated_form_model.dart';

const _repo = 'https://repo.example.com/fdroid/repo';
const _appId = 'com.example.app';

final _index = jsonEncode({
  'packages': {
    _appId: {
      'metadata': {
        'name': {'en-US': 'Example'},
      },
      'versions': {
        'a': {
          'added': 1792000000000,
          'file': {'name': '/Example-1.0.apk'},
          'manifest': {
            'versionName': '1.0',
            'versionCode': 10,
            'nativecode': ['arm64-v8a'],
          },
        },
      },
    },
  },
});

Map<String, dynamic> _settings(List<String> headerLines) => {
  'appIdOrName': _appId,
  if (headerLines.isNotEmpty)
    'requestHeader': [
      for (final line in headerLines) {'requestHeader': line},
    ],
};

/// Records the headers the (mirrored) base [sourceRequest] would send for the
/// index request, so the test covers the settings-to-request wiring without
/// needing the Android plugins the real implementation touches.
class _CapturingFDroidRepo extends FDroidRepo {
  final List<(String, Map<String, String>)> requests = [];

  @override
  Future<List<String>> getSupportedAbis() async => ['arm64-v8a'];

  @override
  Future<http.Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Object? postBody,
    Map<String, String>? headers,
  }) async {
    requests.add((
      url,
      {...?await getRequestHeaders(additionalSettings, url), ...?headers},
    ));
    if (url != '$_repo/index-v2.json') {
      return http.Response('Not found', 404);
    }
    return http.Response(
      _index,
      200,
      request: http.Request('GET', Uri.parse(url)),
    );
  }
}

void main() {
  group('FDroidRepo request headers', () {
    test('sends no headers unless configured', () async {
      final source = FDroidRepo();
      expect(
        await source.getRequestHeaders({}, 'https://repo.example.com'),
        isNull,
      );
      expect(
        await source.getRequestHeaders({
          'appIdOrName': _appId,
        }, '$_repo/index-v2.json'),
        isNull,
      );
    });

    test('parses "Name: Value" entries', () async {
      final source = FDroidRepo();
      final headers = await source.getRequestHeaders(
        _settings(['X-Api-Key: s3cret', 'Authorization: Bearer abc:def']),
        '$_repo/index-v2.json',
      );
      expect(headers, {
        'X-Api-Key': 's3cret',
        'Authorization': 'Bearer abc:def',
      });
    });

    test('uses the same headers for APK downloads', () async {
      final source = FDroidRepo();
      final headers = await source.getRequestHeaders(
        _settings(['X-Api-Key: s3cret']),
        '$_repo/Example-1.0.apk',
        forAPKDownload: true,
      );
      expect(headers, {'X-Api-Key': 's3cret'});
    });

    test('ignores entries without a name or a value', () async {
      final source = FDroidRepo();
      final headers = await source.getRequestHeaders(
        _settings(['not a header', ':nameless', 'Ok: yes']),
        '$_repo/index-v2.json',
      );
      expect(headers, {'Ok': 'yes'});
    });

    test('exposes the Request headers section in the app settings', () {
      final items = FDroidRepo().additionalSourceAppSpecificSettingFormItems
          .expand((e) => e)
          .toList();
      final subForm = items.whereType<GeneratedFormSubForm>().firstWhere(
        (i) => i.key == 'requestHeader',
      );
      final field = subForm.items
          .expand((e) => e)
          .whereType<GeneratedFormTextField>()
          .firstWhere((i) => i.key == 'requestHeader');
      expect(field.required, isFalse);
      expect(subForm.value, isEmpty);
    });

    test('index request carries the configured headers', () async {
      final source = _CapturingFDroidRepo();
      final details = await source.getLatestAPKDetails(
        '$_repo?appId=$_appId',
        _settings(['X-Api-Key: s3cret']),
      );
      expect(details.apkUrls.map((e) => e.value), ['$_repo/Example-1.0.apk']);
      expect(source.requests, isNotEmpty);
      final (url, headers) = source.requests.first;
      expect(url, '$_repo/index-v2.json');
      expect(headers['X-Api-Key'], 's3cret');
    });
  });
}
