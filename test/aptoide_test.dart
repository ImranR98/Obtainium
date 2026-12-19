import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:obtainium/app_sources/aptoide.dart';
import 'package:obtainium/custom_errors.dart';

class _FakeAptoide extends Aptoide {
  final Future<Response> Function(String url) handler;
  final requests = <String>[];

  _FakeAptoide(this.handler);

  @override
  Future<Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Map<String, String>? headers,
    Object? postBody,
  }) {
    requests.add(url);
    return handler(url);
  }
}

Response _getAppResponse({String packageName = 'com.example.app'}) => Response(
  jsonEncode({
    'nodes': {
      'meta': {
        'data': {
          'id': 123,
          'name': 'Example App',
          'package': packageName,
          'uname': 'example-app',
          'developer': {'name': 'Example Dev'},
          'updated': '2026-12-01 10:00:00',
          'file': {
            'vername': '2.0.0',
            'path': 'https://pool.apk.aptoide.com/example/app-2.0.0.apk',
          },
        },
      },
    },
  }),
  200,
);

void main() {
  test(
    'resolves the app via package_uname API instead of the HTML page',
    () async {
      final source = _FakeAptoide((url) async => _getAppResponse());
      final details = await source.getLatestAPKDetails(
        'https://example-app.en.aptoide.com',
        const {},
      );
      expect(source.requests, [
        'https://ws2.aptoide.com/api/7/getApp?package_uname=example-app',
      ]);
      expect(details.version, '2.0.0');
      expect(details.appId, 'com.example.app');
      expect(details.names.name, 'Example App');
      expect(details.names.author, 'Example Dev');
      expect(
        details.apkUrls.single.value,
        'https://pool.apk.aptoide.com/example/app-2.0.0.apk',
      );
      expect(details.releaseDate, DateTime.parse('2026-12-01 10:00:00'));
    },
  );

  test('infers the package ID from the same API response', () async {
    final source = _FakeAptoide((url) async => _getAppResponse());
    expect(
      await source.tryInferringAppId('https://example-app.en.aptoide.com'),
      'com.example.app',
    );
    expect(source.requests.single, contains('package_uname=example-app'));
  });

  test('throws NoReleasesError when the API returns no app data', () async {
    final source = _FakeAptoide(
      (url) async => Response(
        jsonEncode({
          'info': {'status': 'FAIL'},
        }),
        200,
      ),
    );
    await expectLater(
      source.getLatestAPKDetails(
        'https://example-app.en.aptoide.com',
        const {},
      ),
      throwsA(isA<NoReleasesError>()),
    );
  });
}
