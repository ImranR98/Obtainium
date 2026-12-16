import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/app_sources/direct_apk_link.dart';
import 'package:obtainium/app_sources/html.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/utils/apk_version_hash.dart';

import 'support/apk_fixtures.dart';

class _PageHtml extends HTML {
  _PageHtml(this.page);

  final String page;

  @override
  Future<http.Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Object? postBody,
    Map<String, String>? headers,
  }) async {
    return http.Response(
      page,
      200,
      request: http.Request('GET', Uri.parse(url)),
    );
  }
}

class _RangeHttpServer {
  _RangeHttpServer._(
    this._server,
    this.bytes, {
    required this.supportsRange,
    this.etag,
  });

  final HttpServer _server;
  final Uint8List bytes;
  final bool supportsRange;
  final String? etag;
  int apkRequests = 0;

  static Future<_RangeHttpServer> start(
    Uint8List bytes, {
    bool supportsRange = true,
    String? etag,
  }) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final result = _RangeHttpServer._(
      server,
      bytes,
      supportsRange: supportsRange,
      etag: etag,
    );
    server.listen(result._handle);
    return result;
  }

  String get origin => 'http://127.0.0.1:${_server.port}';

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    if (request.uri.path != '/app.apk') {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    apkRequests++;
    if (etag != null) {
      response.headers.set(HttpHeaders.etagHeader, etag!);
    }
    final range = request.headers.value(HttpHeaders.rangeHeader);
    if (!supportsRange || range == null) {
      response.contentLength = bytes.length;
      response.add(bytes);
      await response.close();
      return;
    }
    final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
    if (match == null) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      await response.close();
      return;
    }
    final start = int.parse(match.group(1)!);
    final end = int.parse(match.group(2)!);
    if (start < 0 || start >= bytes.length) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      await response.close();
      return;
    }
    final clampedEnd = end < start
        ? start
        : (end < bytes.length ? end : bytes.length - 1);
    response.statusCode = HttpStatus.partialContent;
    response.headers.set(
      HttpHeaders.contentRangeHeader,
      'bytes $start-$clampedEnd/${bytes.length}',
    );
    response.contentLength = clampedEnd - start + 1;
    response.add(Uint8List.sublistView(bytes, start, clampedEnd + 1));
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  late _RangeHttpServer server;
  late Uint8List apk;

  setUp(() async {
    apk = buildApk(versionName: '1.2.3', versionCode: 42);
    server = await _RangeHttpServer.start(apk);
  });

  tearDown(() => server.close());

  Map<String, dynamic> settings({bool extractFromApk = true}) => {
    'allowInsecure': true,
    'defaultPseudoVersioningMethod': 'partialAPKHash',
    installedVersionMatchSetting: InstalledVersionMatch.name.name,
    'extractVersionFromApk': extractFromApk,
  };

  test('uses the APK manifest when no page version is found', () async {
    final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
    final appSettings = settings();

    final details = await html.getLatestAPKDetails(
      '${server.origin}/page.html',
      appSettings,
    );

    expect(details.version, '1.2.3');
    expect(appSettings[extractVersionFromApkSetting], true);
    expect(appSettings[latestVersionIsPseudoSetting], false);
    expect(autoDisabledSettingNotices(appSettings), isEmpty);
    expect(server.apkRequests, greaterThan(0));
  });

  test(
    'auto-disables extraction and falls back when Range is ignored',
    () async {
      await server.close();
      server = await _RangeHttpServer.start(apk, supportsRange: false);
      final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
      final appSettings = settings();

      final details = await html.getLatestAPKDetails(
        '${server.origin}/page.html',
        appSettings,
      );

      expect(details.version, matches(RegExp(r'^[0-9a-f]{8}$')));
      expect(appSettings[extractVersionFromApkSetting], true);
      expect(
        resolveVersionSource(html.versionCapabilities, appSettings),
        VersionSource.apk,
      );
      expect(appSettings[latestVersionIsPseudoSetting], true);
      expect(
        autoDisabledSettingNotices(appSettings)[extractVersionFromApkSetting],
        'rangeUnsupported',
      );
      expect(
        server.apkRequests,
        1,
        reason:
            'the prefix hash from the probe should replace a second download',
      );
    },
  );

  test('uses the probe ETag when the configured fallback is ETag', () async {
    await server.close();
    server = await _RangeHttpServer.start(
      apk,
      supportsRange: false,
      etag: '"abc"',
    );
    final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
    final appSettings = settings()..['defaultPseudoVersioningMethod'] = 'ETag';

    final details = await html.getLatestAPKDetails(
      '${server.origin}/page.html',
      appSettings,
    );

    expect(details.version, etagHash('abc'));
    expect(server.apkRequests, 1);
  });

  test('falls back to the APK link hash without another request', () async {
    await server.close();
    server = await _RangeHttpServer.start(apk, supportsRange: false);
    final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
    final appSettings = settings()
      ..['defaultPseudoVersioningMethod'] = 'APKLinkHash';
    final apkUrl = '${server.origin}/app.apk';

    final details = await html.getLatestAPKDetails(
      '${server.origin}/page.html',
      appSettings,
    );

    expect(details.version, '${apkUrl.hashCode}');
    expect(server.apkRequests, 1);
  });

  test('prefers a page version without contacting the APK', () async {
    final html = _PageHtml(
      '<a href="${server.origin}/app.apk">v9.9.9 Download</a>',
    );
    final appSettings = settings()
      ..['versionExtractionRegEx'] = r'v(\d+\.\d+\.\d+)'
      ..['matchGroupToUse'] = r'$1'
      ..['versionExtractWholePage'] = true;

    final details = await html.getLatestAPKDetails(
      '${server.origin}/page.html',
      appSettings,
    );

    expect(details.version, '9.9.9');
    expect(appSettings[latestVersionIsPseudoSetting], false);
    expect(server.apkRequests, 0);
  });

  test('release date mode errors when no release date is found', () async {
    final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
    final appSettings = settings()
      ..['releaseDateAsVersion'] = true
      ..['defaultPseudoVersioningMethod'] = 'APKLinkHash';

    await expectLater(
      html.getLatestAPKDetails('${server.origin}/page.html', appSettings),
      throwsA(isA<NoReleaseDateError>()),
    );
    expect(server.apkRequests, 0);
  });

  test(
    'release date mode uses the parsed date without APK extraction',
    () async {
      final html = _PageHtml(
        '<a href="${server.origin}/app.apk">Download</a>'
        'Last modified: 2026-01-02',
      );
      final appSettings = settings()
        ..['versionSource'] = 'releaseDate'
        ..['releaseDateRegEx'] = r'Last modified: (.*)'
        ..['releaseDateMatchGroup'] = r'$1'
        ..['versionExtractWholePage'] = true;

      final details = await html.getLatestAPKDetails(
        '${server.origin}/page.html',
        appSettings,
      );

      expect(
        details.version,
        DateTime.parse('2026-01-02').microsecondsSinceEpoch.toString(),
      );
      expect(details.releaseDate, DateTime.parse('2026-01-02'));
      expect(appSettings[latestVersionIsPseudoSetting], true);
      expect(server.apkRequests, 0);
    },
  );

  test('regex mode errors instead of falling back when regex misses', () async {
    final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
    final appSettings = settings()
      ..['versionSource'] = 'regex'
      ..['versionExtractionRegEx'] = r'v(\d+)';

    await expectLater(
      html.getLatestAPKDetails('${server.origin}/page.html', appSettings),
      throwsA(
        isA<NoVersionError>().having(
          (e) => e.message,
          'message',
          'versionRegexNoMatch',
        ),
      ),
    );
    expect(server.apkRequests, 0);
  });

  test('reads versionCode when matching by version code requires it', () async {
    final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
    final appSettings = settings()
      ..[installedVersionMatchSetting] = InstalledVersionMatch.code.name
      ..[versionDetectionSetting] = true
      ..[useVersionCodeAsOSVersionSetting] = true;

    final details = await html.getLatestAPKDetails(
      '${server.origin}/page.html',
      appSettings,
    );

    expect(details.version, '42');
  });

  test('does not attempt APK extraction when the toggle is off', () async {
    final html = _PageHtml('<a href="${server.origin}/app.apk">Download</a>');
    final appSettings = settings(extractFromApk: false);

    final details = await html.getLatestAPKDetails(
      '${server.origin}/page.html',
      appSettings,
    );

    expect(details.version, isNot('1.2.3'));
    expect(appSettings[extractVersionFromApkSetting], false);
    expect(appSettings[latestVersionIsPseudoSetting], true);
    expect(autoDisabledSettingNotices(appSettings), isEmpty);
  });

  test(
    'DirectAPKLink persists the version state on the original settings',
    () async {
      final source = DirectAPKLink();
      final appSettings = <String, dynamic>{
        'allowInsecure': true,
        'defaultPseudoVersioningMethod': 'partialAPKHash',
      };

      final details = await source.getLatestAPKDetails(
        '${server.origin}/app.apk',
        appSettings,
      );

      expect(details.version, '1.2.3');
      expect(appSettings[extractVersionFromApkSetting], true);
      expect(appSettings[latestVersionIsPseudoSetting], false);
    },
  );
}
