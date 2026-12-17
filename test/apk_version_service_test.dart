import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/services/apk_version_service.dart';
import 'package:obtainium/services/http_service.dart';

import 'support/apk_fixtures.dart';

class _RangeServer {
  _RangeServer(this.bytes, {this.supportsRange = true});

  final Uint8List bytes;
  final bool supportsRange;

  Future<http.Response> handle(http.Request request) async {
    final range = request.headers['range'] ?? request.headers['Range'];
    if (!supportsRange || range == null) {
      return http.Response.bytes(bytes, 200, request: request);
    }
    final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
    if (match == null) {
      return http.Response('', 416, request: request);
    }
    final start = int.parse(match.group(1)!);
    final end = int.parse(match.group(2)!);
    if (start < 0 || end < start || end >= bytes.length) {
      return http.Response('', 416, request: request);
    }
    return http.Response.bytes(
      Uint8List.sublistView(bytes, start, end + 1),
      206,
      headers: {
        'content-range': 'bytes $start-$end/${bytes.length}',
        'accept-ranges': 'bytes',
      },
      request: request,
    );
  }
}

void main() {
  ApkVersionService serviceFor(_RangeServer server) {
    final client = MockClient(server.handle);
    final httpService = HttpService(clientFactory: (_) async => client);
    return ApkVersionService(httpService: httpService);
  }

  Future<String> read(
    Uint8List bytes, {
    bool supportsRange = true,
    bool allowVersionCode = false,
  }) {
    return serviceFor(
      _RangeServer(bytes, supportsRange: supportsRange),
    ).readVersion(
      'https://example.com/app.bin',
      additionalSettings: const {},
      allowVersionCode: allowVersionCode,
    );
  }

  test('extracts a version from a standard APK', () async {
    expect(
      await read(buildApk(versionName: '1.2.3', versionCode: 42)),
      '1.2.3',
    );
  });

  test('extracts a version from a stored manifest entry', () async {
    expect(
      await read(
        buildApk(versionName: '2.0.0', versionCode: 200, storedManifest: true),
      ),
      '2.0.0',
    );
  });

  test('falls back to versionCode only when allowed', () async {
    final apk = buildApk(
      versionName: 'ignored',
      versionNameIsReference: true,
      versionCode: 42,
    );

    await expectLater(
      read(apk),
      throwsA(
        isA<ApkVersionUnsupportedException>().having(
          (e) => e.reason,
          'reason',
          'resourceReference',
        ),
      ),
    );
    expect(await read(apk, allowVersionCode: true), '42');
  });

  test('rejects when the server ignores Range', () async {
    try {
      await read(buildApk(), supportsRange: false);
      fail('expected an unsupported result');
    } on ApkVersionUnsupportedException catch (e) {
      expect(e.reason, 'rangeUnsupported');
      expect(e.fallbackPartialHash, isNotNull);
    }
  });

  test('reads version fields from an XAPK manifest', () async {
    final base = buildApk(versionName: '9.9.9');
    final xapk = buildZip([
      FixtureFile(
        'manifest.json',
        utf8.encode(
          jsonEncode({
            'version_name': '2.0.0',
            'version_code': '200',
            'package_name': 'com.example.xapk',
          }),
        ),
      ),
      FixtureFile('base.apk', base, stored: true),
    ]);

    expect(await read(xapk), '2.0.0');
  });

  test('reads the base APK when XAPK JSON has no version name', () async {
    final base = buildApk(versionName: '3.1.4', versionCode: 314);
    final xapk = buildZip([
      FixtureFile(
        'manifest.json',
        utf8.encode(jsonEncode({'version_code': '314'})),
      ),
      FixtureFile('base.apk', base, stored: true),
    ]);

    expect(await read(xapk), '3.1.4');
  });

  test('reads a stored base APK from an APKS bundle', () async {
    final base = buildApk(versionName: '4.5.6', versionCode: 456);
    final apks = buildZip([
      FixtureFile('splits/base-master.apk', base, stored: true),
      FixtureFile('split_config.en.apk', base, stored: true),
      const FixtureFile('toc.pb', [0], stored: true),
    ]);

    expect(await read(apks), '4.5.6');
  });

  test('rejects a compressed nested APK', () async {
    final base = buildApk(versionName: '4.5.6');
    final apks = buildZip([
      FixtureFile('splits/base-master.apk', base),
      const FixtureFile('toc.pb', [0], stored: true),
    ]);

    await expectLater(
      read(apks),
      throwsA(
        isA<ApkVersionUnsupportedException>().having(
          (e) => e.reason,
          'reason',
          'compressedBundle',
        ),
      ),
    );
  });

  test('rejects an unrecognized archive', () async {
    final zip = buildZip([
      FixtureFile('readme.txt', utf8.encode('nothing here'), stored: true),
    ]);

    await expectLater(
      read(zip),
      throwsA(
        isA<ApkVersionUnsupportedException>().having(
          (e) => e.reason,
          'reason',
          'notAnApk',
        ),
      ),
    );
  });
}
