import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/app_sources/googledrive.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/source_provider.dart';

import 'support/apk_fixtures.dart';

class _FakeDriveServer {
  _FakeDriveServer._(this._server);

  final HttpServer _server;
  final Map<String, Uint8List> files = {};
  final Map<String, String> fileNames = {};
  final Map<String, String> contentDispositions = {};
  final Map<String, String> lastModifiedByFile = {};
  final Map<String, String> requiredUuidByFile = {};
  final Map<String, String> folderHtmlById = {};
  final Map<String, String> viewHtmlById = {};
  final Set<String> forbiddenIds = {};
  final Set<String> quotaExceededIds = {};
  bool supportsRange = true;
  int viewRequests = 0;

  static Future<_FakeDriveServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = _FakeDriveServer._(server);
    server.listen(fake._handle);
    return fake;
  }

  Uri get baseUri => Uri.parse('http://127.0.0.1:${_server.port}');

  Future<void> _handle(HttpRequest request) async {
    final res = request.response;
    final path = request.uri.path;
    final id = request.uri.queryParameters['id'];

    final viewMatch = RegExp(r'^/file/d/([^/]+)/view$').firstMatch(path);
    if (viewMatch != null) {
      viewRequests++;
      final viewId = viewMatch.group(1)!;
      final html = viewHtmlById[viewId];
      if (html == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.html;
      res.write(html);
      await res.close();
      return;
    }

    if (path == '/embeddedfolderview') {
      if (id != null && forbiddenIds.contains(id)) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }
      final html = id == null ? null : folderHtmlById[id];
      if (html == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      res.statusCode = HttpStatus.ok;
      res.headers.contentType = ContentType.html;
      res.write(html);
      await res.close();
      return;
    }

    if (path == '/download') {
      if (id == null) {
        res.statusCode = HttpStatus.badRequest;
        await res.close();
        return;
      }
      if (forbiddenIds.contains(id)) {
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }
      if (quotaExceededIds.contains(id)) {
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.html;
        if (request.method != 'HEAD') {
          res.write(
            '<html><body><p>Sorry, you can\'t view or download this file at '
            'this time. Too many users have viewed or downloaded this file '
            'recently.</p></body></html>',
          );
        }
        await res.close();
        return;
      }
      final bytes = files[id];
      if (bytes == null) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final requiredUuid = requiredUuidByFile[id];
      if (requiredUuid != null &&
          request.uri.queryParameters['uuid'] != requiredUuid) {
        res.statusCode = HttpStatus.ok;
        res.headers.contentType = ContentType.html;
        if (request.method != 'HEAD') {
          res.write(
            '<!DOCTYPE html><html><body>'
            '<form id="download-form" action="${baseUri.toString()}/download" method="get">'
            '<input type="hidden" name="id" value="$id">'
            '<input type="hidden" name="export" value="download">'
            '<input type="hidden" name="confirm" value="t">'
            '<input type="hidden" name="uuid" value="$requiredUuid">'
            '</form></body></html>',
          );
        }
        await res.close();
        return;
      }

      res.headers.contentType = ContentType.binary;
      final cd =
          contentDispositions[id] ??
          'attachment; filename="${fileNames[id] ?? '$id.apk'}"';
      res.headers.set('content-disposition', cd);
      final lastMod = lastModifiedByFile[id];
      if (lastMod != null) {
        res.headers.set(HttpHeaders.lastModifiedHeader, lastMod);
      }
      if (supportsRange) {
        res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      }

      if (request.method == 'HEAD') {
        res.statusCode = HttpStatus.ok;
        res.headers.set(HttpHeaders.contentLengthHeader, bytes.length);
        await res.close();
        return;
      }

      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (!supportsRange || range == null) {
        res.statusCode = HttpStatus.ok;
        res.contentLength = bytes.length;
        res.add(bytes);
        await res.close();
        return;
      }

      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range);
      if (match == null) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        await res.close();
        return;
      }
      final start = int.parse(match.group(1)!);
      final end = int.parse(match.group(2)!);
      if (start < 0 || start >= bytes.length) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        await res.close();
        return;
      }
      final clampedEnd = end < start
          ? start
          : (end < bytes.length ? end : bytes.length - 1);
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$clampedEnd/${bytes.length}',
      );
      res.contentLength = clampedEnd - start + 1;
      res.add(Uint8List.sublistView(bytes, start, clampedEnd + 1));
      await res.close();
      return;
    }

    res.statusCode = HttpStatus.notFound;
    await res.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  group('GoogleDrive URL detection and standardization', () {
    final source = GoogleDrive();

    test('SourceProvider resolves Google Drive hosts', () {
      final provider = SourceProvider();
      expect(
        provider.getSource(
          'https://drive.google.com/file/d/1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT/view?usp=drivesdk',
        ),
        isA<GoogleDrive>(),
      );
      expect(
        provider.getSource(
          'https://drive.usercontent.google.com/download?id=1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT&export=download',
        ),
        isA<GoogleDrive>(),
      );
    });

    test('standardizes file URL variants to canonical view URL', () {
      const expected =
          'https://drive.google.com/file/d/1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT/view';
      expect(
        source.standardizeUrl(
          'https://drive.google.com/file/d/1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT/view?usp=drivesdk',
        ),
        expected,
      );
      expect(
        source.standardizeUrl(
          'https://drive.usercontent.google.com/download?id=1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT&export=download',
        ),
        expected,
      );
      expect(
        source.standardizeUrl(
          'https://drive.google.com/uc?id=1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT&export=download',
        ),
        expected,
      );
      expect(
        source.standardizeUrl(
          'https://drive.google.com/open?id=1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT',
        ),
        expected,
      );
      expect(
        source.standardizeUrl(
          'https://drive.google.com/file/u/0/d/1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT/edit?resourcekey=0-abcDEF',
        ),
        '$expected?resourcekey=0-abcDEF',
      );
    });

    test('standardizes folder URL variants to canonical folder URL', () {
      const expected =
          'https://drive.google.com/drive/folders/1FolderIdExample12345';
      expect(
        source.standardizeUrl(
          'https://drive.google.com/drive/folders/1FolderIdExample12345?usp=sharing',
        ),
        expected,
      );
      expect(
        source.standardizeUrl(
          'https://drive.google.com/drive/u/0/folders/1FolderIdExample12345?resourcekey=0-xyz',
        ),
        '$expected?resourcekey=0-xyz',
      );
      expect(
        source.standardizeUrl(
          'https://drive.google.com/embeddedfolderview?id=1FolderIdExample12345#list',
        ),
        expected,
      );
      expect(
        source.standardizeUrl(
          'https://drive.google.com/folderview?id=1FolderIdExample12345',
        ),
        expected,
      );
    });

    test('rejects invalid Google Drive URLs', () {
      expect(
        () => source.standardizeUrl('https://drive.google.com/drive/my-drive'),
        throwsA(isA<InvalidURLError>()),
      );
      expect(
        () => source.standardizeUrl('https://drive.google.com/file/d/abc/view'),
        throwsA(isA<InvalidURLError>()),
      );
    });
  });

  group('GoogleDrive file and folder resolution', () {
    late _FakeDriveServer server;
    late GoogleDrive source;

    setUp(() async {
      server = await _FakeDriveServer.start();
      source = GoogleDrive(
        driveBaseUri: server.baseUri,
        downloadBaseUri: server.baseUri,
      );
    });

    tearDown(() async {
      await server.close();
    });

    test(
      'extracts APK manifest version, filename, size, and release date',
      () async {
        const fileId = '1YssjLGfKdFhebjT_luD7q2hM7GhRjxpT';
        final apk = buildApk(versionName: '5.2', versionCode: 52);
        server.files[fileId] = apk;
        server.fileNames[fileId] = 'Rootworld Premium v.5.2.apk';
        server.lastModifiedByFile[fileId] = 'Mon, 23 Sep 2019 06:07:11 GMT';

        final settings = <String, dynamic>{};
        final details = await source.getLatestAPKDetails(
          'https://drive.google.com/file/d/$fileId/view',
          settings,
        );

        expect(details.version, '5.2');
        expect(details.names.author, 'Google Drive');
        expect(details.names.name, 'Rootworld Premium v.5.2');
        expect(details.apkSizeBytes, apk.length);
        expect(details.releaseDate, DateTime.utc(2019, 9, 23, 6, 7, 11));
        expect(details.apkUrls, hasLength(1));
        expect(details.apkUrls.first.key, 'Rootworld Premium v.5.2.apk');
        expect(details.apkUrls.first.value, contains('id=$fileId'));
        expect(details.apkUrls.first.value, contains('confirm=t'));
        expect(persistedVersionIsPseudo(TypedSettings(settings)), isFalse);
      },
    );

    test('follows download warning form with uuid token', () async {
      const fileId = '1LargeFileIdExample12345';
      final apk = buildApk(versionName: '3.1.4', versionCode: 314);
      server.files[fileId] = apk;
      server.fileNames[fileId] = 'LargeApp-3.1.4.apk';
      server.requiredUuidByFile[fileId] =
          '88edad6f-571d-43ca-bad0-a9f61778aa8b';

      final details = await source.getLatestAPKDetails(
        'https://drive.google.com/file/d/$fileId/view',
        <String, dynamic>{},
      );

      expect(details.version, '3.1.4');
      expect(details.apkUrls.first.key, 'LargeApp-3.1.4.apk');
      expect(
        details.apkUrls.first.value,
        contains('uuid=88edad6f-571d-43ca-bad0-a9f61778aa8b'),
      );
    });

    test('parses RFC 5987 filename* from Content-Disposition', () async {
      const fileId = '1Utf8FileIdExample12345';
      final apk = buildApk(versionName: '2.0.0', versionCode: 20);
      server.files[fileId] = apk;
      server.contentDispositions[fileId] =
          "attachment; filename=\"fallback.apk\"; filename*=UTF-8''My%20App%20v2.0.apk";

      final details = await source.getLatestAPKDetails(
        'https://drive.google.com/file/d/$fileId/view',
        <String, dynamic>{},
      );

      expect(details.apkUrls.first.key, 'My App v2.0.apk');
      expect(details.names.name, 'My App v2.0');
    });

    test('supports regex and releaseDate version sources', () async {
      const fileId = '1RegexFileIdExample12345';
      server.files[fileId] = buildApk(versionName: '1.0', versionCode: 1);
      server.fileNames[fileId] = 'CoolApp_v4.8.1-release.apk';
      server.lastModifiedByFile[fileId] = 'Tue, 01 Apr 2025 12:00:00 GMT';

      final regexDetails = await source.getLatestAPKDetails(
        'https://drive.google.com/file/d/$fileId/view',
        <String, dynamic>{
          versionSourceSetting: VersionSource.regex.name,
          'versionExtractionRegEx': r'v(\d+\.\d+\.\d+)',
          'matchGroupToUse': r'$1',
        },
      );
      expect(regexDetails.version, '4.8.1');

      final dateDetails = await source.getLatestAPKDetails(
        'https://drive.google.com/file/d/$fileId/view',
        <String, dynamic>{versionSourceSetting: VersionSource.releaseDate.name},
      );
      expect(
        dateDetails.version,
        DateTime.utc(2025, 4, 1, 12, 0, 0).microsecondsSinceEpoch.toString(),
      );
    });

    test('falls back to pseudo-version when Range is unsupported', () async {
      const fileId = '1NoRangeFileIdExample123';
      server.supportsRange = false;
      server.files[fileId] = buildApk(versionName: '1.0', versionCode: 1);
      server.fileNames[fileId] = 'NoRange.apk';

      final settings = <String, dynamic>{};
      final details = await source.getLatestAPKDetails(
        'https://drive.google.com/file/d/$fileId/view',
        settings,
      );

      expect(details.version, isNotEmpty);
      expect(persistedVersionIsPseudo(TypedSettings(settings)), isTrue);
      expect(
        autoDisabledSettingNotices(settings),
        contains(extractVersionFromApkSetting),
      );
    });

    test('reports clear errors for private files and quota exceeded', () async {
      server.forbiddenIds.add('1PrivateFileId123456');
      await expectLater(
        () => source.getLatestAPKDetails(
          'https://drive.google.com/file/d/1PrivateFileId123456/view',
          <String, dynamic>{},
        ),
        throwsA(isA<ObtainiumError>()),
      );

      server.quotaExceededIds.add('1QuotaFileId12345678');
      await expectLater(
        () => source.getLatestAPKDetails(
          'https://drive.google.com/file/d/1QuotaFileId12345678/view',
          <String, dynamic>{},
        ),
        throwsA(isA<ObtainiumError>()),
      );
    });

    test(
      'lists public folder APKs, sorts naturally, and extracts latest version',
      () async {
        const folderId = '1PublicFolderId123456';
        const oldId = '1OldApkFileId12345678';
        const newId = '1NewApkFileId12345678';
        server.files[oldId] = buildApk(versionName: '2.0', versionCode: 20);
        server.fileNames[oldId] = 'MyApp-v2.0.apk';
        server.files[newId] = buildApk(versionName: '10.0', versionCode: 100);
        server.fileNames[newId] = 'MyApp-v10.0.apk';
        server.lastModifiedByFile[newId] = 'Wed, 15 Jan 2026 08:30:00 GMT';
        server.folderHtmlById[folderId] =
            '''
<!DOCTYPE html>
<html>
<head><title>MyApp Releases</title></head>
<body>
  <div class="flip-entries">
    <div class="flip-entry">
      <a href="https://drive.google.com/drive/folders/1SubFolderId12345">
        <div class="flip-entry-title">Older</div>
      </a>
    </div>
    <div class="flip-entry">
      <a href="https://drive.google.com/file/d/1ReadmeFileId12345/view">
        <div class="flip-entry-title">README.txt</div>
      </a>
    </div>
    <div class="flip-entry">
      <a href="https://drive.google.com/file/d/$newId/view">
        <div class="flip-entry-title">MyApp-v10.0.apk</div>
      </a>
    </div>
    <div class="flip-entry">
      <a href="https://drive.google.com/file/d/$oldId/view">
        <div class="flip-entry-title">MyApp-v2.0.apk</div>
      </a>
    </div>
  </div>
</body>
</html>
''';

        final details = await source.getLatestAPKDetails(
          'https://drive.google.com/drive/folders/$folderId',
          <String, dynamic>{},
        );

        expect(details.names.name, 'MyApp Releases');
        expect(details.version, '10.0');
        expect(details.releaseDate, DateTime.utc(2026, 1, 15, 8, 30, 0));
        expect(details.apkUrls.map((e) => e.key).toList(), [
          'MyApp-v2.0.apk',
          'MyApp-v10.0.apk',
        ]);
      },
    );

    test(
      'extracts owner from view page, strips @gmail.com, and skips on update checks',
      () async {
        const fileId = '1OwnerFileIdExample12345';
        server.files[fileId] = buildApk(versionName: '5.2', versionCode: 52);
        server.fileNames[fileId] = 'Rootworld Premium v.5.2.apk';
        server.viewHtmlById[fileId] =
            '<html><script>window.viewerData = {itemJson: '
            '[null,"Rootworld Premium v.5.2.apk",null,"droidoff15@gmail.com",1]};'
            '</script></html>';

        final addDetails = await source.getLatestAPKDetailsWithContext(
          'https://drive.google.com/file/d/$fileId/view',
          <String, dynamic>{},
        );
        expect(addDetails.names.author, 'droidoff15');
        expect(server.viewRequests, 1);

        final existingApp = App(
          id: 'com.example.rootworld',
          url: 'https://drive.google.com/file/d/$fileId/view',
          author: addDetails.names.author,
          name: addDetails.names.name,
          installedVersion: '5.2',
          latestVersion: '5.2',
          apkUrls: addDetails.apkUrls,
          preferredApkIndex: 0,
          additionalSettings: const {},
        );
        final updateDetails = await source.getLatestAPKDetailsWithContext(
          'https://drive.google.com/file/d/$fileId/view',
          <String, dynamic>{},
          currentApp: existingApp,
        );
        expect(updateDetails.names.author, 'droidoff15');
        expect(server.viewRequests, 1);
      },
    );

    test('preserves non-gmail owner domains', () async {
      const fileId = '1WorkOwnerFileId123456';
      server.files[fileId] = buildApk(versionName: '1.0', versionCode: 1);
      server.fileNames[fileId] = 'WorkApp.apk';
      server.viewHtmlById[fileId] =
          '<html><script>itemJson: [null,"WorkApp.apk","dev@example.org"];</script></html>';

      final details = await source.getLatestAPKDetails(
        'https://drive.google.com/file/d/$fileId/view',
        <String, dynamic>{},
      );
      expect(details.names.author, 'dev@example.org');
    });
  });
}
