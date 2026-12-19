import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:html/parser.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/version_plan.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/services/apk_version_service.dart';
import 'package:obtainium/utils/apk_version_hash.dart';
import 'package:obtainium/utils/string_compare.dart';

enum _DriveTargetType { file, folder }

class _DriveTarget {
  final _DriveTargetType type;
  final String id;
  final String? resourceKey;

  const _DriveTarget({required this.type, required this.id, this.resourceKey});
}

class _DriveFolderEntry {
  final String id;
  final String name;
  final String? resourceKey;

  const _DriveFolderEntry({
    required this.id,
    required this.name,
    this.resourceKey,
  });
}

class _ResolvedDriveFile {
  final String downloadUrl;
  final String fileName;
  final int? sizeBytes;
  final DateTime? lastModified;

  const _ResolvedDriveFile({
    required this.downloadUrl,
    required this.fileName,
    this.sizeBytes,
    this.lastModified,
  });
}

class GoogleDrive extends AppSource {
  static final RegExp _idRegExp = RegExp(r'^[a-zA-Z0-9_-]{8,}$');
  static final RegExp _filePathRegExp = RegExp(
    r'^/(?:u/\d+/)?file/(?:u/\d+/)?d/([a-zA-Z0-9_-]{8,})(?:/|$)',
    caseSensitive: false,
  );
  static final RegExp _folderPathRegExp = RegExp(
    r'^/drive/(?:mobile/)?(?:u/\d+/)?folders/([a-zA-Z0-9_-]{8,})(?:/|$)',
    caseSensitive: false,
  );
  static final RegExp _queryFilePathRegExp = RegExp(
    r'^/(?:u/\d+/)?(?:uc|open|download)/?$',
    caseSensitive: false,
  );
  static final RegExp _queryFolderPathRegExp = RegExp(
    r'^/(?:u/\d+/)?(?:folderview|embeddedfolderview)/?$',
    caseSensitive: false,
  );

  final ApkVersionService _apkVersionService;
  final HttpService _httpService;
  final Uri _driveBaseUri;
  final Uri _downloadBaseUri;

  @override
  VersionCapabilities get versionCapabilities => const VersionCapabilities(
    html: true,
    supportsReleaseDate: true,
    nativeCodeMatching: true,
    regexAvailable: true,
  );

  GoogleDrive({
    ApkVersionService? apkVersionService,
    HttpService? httpService,
    Uri? driveBaseUri,
    Uri? downloadBaseUri,
  }) : _httpService = httpService ?? HttpService(),
       _apkVersionService =
           apkVersionService ??
           ApkVersionService(httpService: httpService ?? HttpService()),
       _driveBaseUri = driveBaseUri ?? Uri.parse('https://drive.google.com'),
       _downloadBaseUri =
           downloadBaseUri ??
           Uri.parse('https://drive.usercontent.google.com') {
    name = 'Google Drive';
    hosts = ['drive.google.com', 'drive.usercontent.google.com'];
    trustedApkHosts = ['drive.usercontent.google.com', 'googleusercontent.com'];
    suppressStandardVersionExtraction = true;
    showReleaseDateAsVersionToggle = true;
    changeLogPageIsStandardUrl = true;
    allowIncludeZips = true;
    allowIncludeTarballs = true;
  }

  /// Extracts the file/folder ID and optional `resourcekey` from supported
  /// Google Drive web and download URL formats, or returns null if invalid.
  _DriveTarget? _parseDriveTarget(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasAuthority) {
      return null;
    }
    final host = uri.host.toLowerCase();
    if (!hostChanged && !matchesHost(host)) {
      return null;
    }
    final resourceKey = uri.queryParameters['resourcekey']?.trim();
    final normalizedResourceKey = resourceKey != null && resourceKey.isNotEmpty
        ? resourceKey
        : null;

    final fileMatch = _filePathRegExp.firstMatch(uri.path);
    if (fileMatch != null) {
      return _DriveTarget(
        type: _DriveTargetType.file,
        id: fileMatch.group(1)!,
        resourceKey: normalizedResourceKey,
      );
    }

    final folderMatch = _folderPathRegExp.firstMatch(uri.path);
    if (folderMatch != null) {
      return _DriveTarget(
        type: _DriveTargetType.folder,
        id: folderMatch.group(1)!,
        resourceKey: normalizedResourceKey,
      );
    }

    final queryId = uri.queryParameters['id']?.trim();
    if (queryId != null && _idRegExp.hasMatch(queryId)) {
      if (_queryFolderPathRegExp.hasMatch(uri.path)) {
        return _DriveTarget(
          type: _DriveTargetType.folder,
          id: queryId,
          resourceKey: normalizedResourceKey,
        );
      }
      if (_queryFilePathRegExp.hasMatch(uri.path)) {
        return _DriveTarget(
          type: _DriveTargetType.file,
          id: queryId,
          resourceKey: normalizedResourceKey,
        );
      }
    }

    return null;
  }

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    final target = _parseDriveTarget(url);
    if (target == null) {
      throw InvalidURLError(name)..url = url;
    }
    final query = target.resourceKey != null
        ? {'resourcekey': target.resourceKey!}
        : null;
    if (target.type == _DriveTargetType.folder) {
      return Uri(
        scheme: 'https',
        host: 'drive.google.com',
        path: '/drive/folders/${target.id}',
        queryParameters: query,
      ).toString();
    }
    return Uri(
      scheme: 'https',
      host: 'drive.google.com',
      path: '/file/d/${target.id}/view',
      queryParameters: query,
    ).toString();
  }

  /// Builds the direct download URL; `confirm=t` bypasses Google Drive's
  /// virus-scan warning page for large/executable files without auth or API keys.
  String _buildDownloadUrl(
    String fileId, {
    String? resourceKey,
    Map<String, String>? extraParams,
  }) {
    final params = <String, String>{
      'id': fileId,
      'export': 'download',
      'confirm': 't',
      if (resourceKey != null && resourceKey.isNotEmpty)
        'resourcekey': resourceKey,
      ...?extraParams,
    };
    return _downloadBaseUri
        .replace(path: '/download', queryParameters: params)
        .toString();
  }

  String _buildEmbeddedFolderUrl(String folderId, {String? resourceKey}) {
    final params = <String, String>{
      'id': folderId,
      if (resourceKey != null && resourceKey.isNotEmpty)
        'resourcekey': resourceKey,
    };
    return _driveBaseUri
        .replace(path: '/embeddedfolderview', queryParameters: params)
        .toString();
  }

  Future<http.Response> _sendRequest(
    String method,
    String url,
    Map<String, dynamic> additionalSettings,
  ) async {
    final merged = Map<String, dynamic>.from(additionalSettings)
      ..['url'] = url
      ..['allowInsecureRedirects'] = allowInsecureRedirects;
    final headers = await getRequestHeaders(merged, url);
    return _httpService.request(method, headers, merged);
  }

  static bool _isLoginUri(Uri? uri) {
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host == 'accounts.google.com' ||
        uri.path.toLowerCase().contains('servicelogin');
  }

  static bool _isHtmlContentType(String? contentType) {
    if (contentType == null) return false;
    final lower = contentType.toLowerCase();
    return lower.contains('text/html') ||
        lower.contains('application/xhtml+xml');
  }

  /// Extracts a sanitized filename from `Content-Disposition`, preferring RFC
  /// 5987 `filename*=` (UTF-8 for non-ASCII files) over `filename=` (ASCII).
  static String? _parseContentDispositionFilename(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    final extendedMatch = RegExp(
      r"filename\*\s*=\s*(?:[^']*'[^']*')([^;\r\n]+)",
      caseSensitive: false,
    ).firstMatch(header);
    String? raw;
    if (extendedMatch != null) {
      raw = extendedMatch.group(1)?.trim();
      if (raw != null) {
        if (raw.startsWith('"') && raw.endsWith('"') && raw.length >= 2) {
          raw = raw.substring(1, raw.length - 1);
        }
        try {
          raw = Uri.decodeFull(raw);
        } catch (_) {}
      }
    }

    // Falling back to filename= (the only parameter sent for ASCII files).
    if (raw == null || raw.isEmpty) {
      final basicMatch = RegExp(
        r'filename\s*=\s*(?:"((?:[^"\\]|\\.)*)"|([^;\r\n]+))',
        caseSensitive: false,
      ).firstMatch(header);
      if (basicMatch != null) {
        raw = (basicMatch.group(1) ?? basicMatch.group(2))?.trim();
        if (raw != null) {
          raw = raw.replaceAll(r'\"', '"');
        }
      }
    }
    if (raw == null || raw.isEmpty) return null;
    final basename = raw.replaceAll('\\', '/').split('/').last.trim();
    if (basename.isEmpty || basename == '.' || basename == '..') {
      return null;
    }
    return basename;
  }

  static DateTime? _parseLastModified(String? header) {
    if (header == null || header.trim().isEmpty) return null;
    try {
      return HttpDate.parse(header.trim()).toUtc();
    } catch (_) {
      return DateTime.tryParse(header.trim())?.toUtc();
    }
  }

  /// Parses Google Drive's virus-scan confirmation `<form id="download-form">`
  /// and merges its hidden inputs (such as `uuid`) into the confirmed URL.
  static String? _extractConfirmedDownloadUrlFromHtml(
    String htmlBody,
    Uri baseUri,
  ) {
    final doc = parse(htmlBody);
    final form = doc.querySelector('#download-form');
    if (form == null) return null;
    final action = form.attributes['action']?.trim();
    if (action == null || action.isEmpty) return null;
    final actionUri = baseUri.resolve(action);
    final params = Map<String, String>.from(actionUri.queryParameters);
    for (final input in form.querySelectorAll('input[name]')) {
      final key = input.attributes['name']?.trim();
      if (key == null || key.isEmpty) continue;
      params[key] = input.attributes['value'] ?? '';
    }
    return actionUri.replace(queryParameters: params).toString();
  }

  static Never _throwHtmlDownloadError(String htmlBody, Uri? responseUri) {
    if (_isLoginUri(responseUri)) {
      throw ObtainiumError(tr('googleDriveNotPublic'));
    }
    final lower = htmlBody.toLowerCase();
    if (lower.contains('quota exceeded') ||
        lower.contains('too many users have viewed or downloaded')) {
      throw ObtainiumError(tr('googleDriveQuotaExceeded'));
    }
    if (lower.contains('you need access') ||
        lower.contains('request access') ||
        lower.contains('accounts.google.com/servicelogin')) {
      throw ObtainiumError(tr('googleDriveNotPublic'));
    }
    throw NoAPKError();
  }

  static String _stripContainerExtension(String fileName) {
    final lower = fileName.toLowerCase();
    for (final ext in [
      ...AppSource.tarballExtensions,
      ...AppSource.apkContainerExtensions,
      ...AppSource.archiveExtensions,
    ]) {
      if (lower.endsWith(ext) && fileName.length > ext.length) {
        return fileName.substring(0, fileName.length - ext.length).trim();
      }
    }
    return fileName;
  }

  static const int _maxWarningHtmlBytes = 256 * 1024;

  static void _ensureAccessible(Uri? uri, int statusCode) {
    if (_isLoginUri(uri) || statusCode == 401 || statusCode == 403) {
      throw ObtainiumError(tr('googleDriveNotPublic'));
    }
  }

  /// Sends a streamed GET and only buffers the body (up to [_maxWarningHtmlBytes])
  /// when the response is HTML; non-HTML streams are cancelled immediately so a
  /// binary APK is never downloaded during metadata resolution.
  Future<
    ({
      Uri finalUri,
      int statusCode,
      Map<String, String> headers,
      String? htmlBody,
    })
  >
  _probeStreamedGet(String url, Map<String, dynamic> additionalSettings) async {
    final merged = Map<String, dynamic>.from(additionalSettings)
      ..['url'] = url
      ..['allowInsecureRedirects'] = allowInsecureRedirects;
    final headers = await getRequestHeaders(merged, url);
    final resEntry = await _httpService.requestStream('GET', headers, merged);
    final res = resEntry.value;
    try {
      _ensureAccessible(resEntry.key, res.statusCode);
      if (res.statusCode != 200) {
        throw getObtainiumHttpError(
          http.Response(
            '',
            res.statusCode,
            headers: res.headers,
            reasonPhrase: res.reasonPhrase,
            request: res.request,
          ),
        );
      }
      String? htmlBody;
      if (_isHtmlContentType(res.headers['content-type'])) {
        final bytes = await readStreamPrefix(res.stream, _maxWarningHtmlBytes);
        htmlBody = utf8.decode(bytes, allowMalformed: true);
      }
      return (
        finalUri: resEntry.key,
        statusCode: res.statusCode,
        headers: res.headers,
        htmlBody: htmlBody,
      );
    } finally {
      await cancelStreamedResponse(res);
    }
  }

  /// Follows Google Drive's HTML download warning page via streamed GET,
  /// extracts the confirmed download URL from `#download-form`, and re-probes
  /// it with HEAD.
  Future<({String downloadUrl, Map<String, String> headers})>
  _followWarningForm(
    String downloadUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    final probed = await _probeStreamedGet(downloadUrl, additionalSettings);
    if (probed.htmlBody == null) {
      return (downloadUrl: downloadUrl, headers: probed.headers);
    }
    final confirmedUrl = _extractConfirmedDownloadUrlFromHtml(
      probed.htmlBody!,
      probed.finalUri,
    );
    if (confirmedUrl == null) {
      _throwHtmlDownloadError(probed.htmlBody!, probed.finalUri);
    }
    final confirmedHead = await _sendRequest(
      'HEAD',
      confirmedUrl,
      additionalSettings,
    );
    _ensureAccessible(confirmedHead.request?.url, confirmedHead.statusCode);
    if (confirmedHead.statusCode == 200 &&
        _isHtmlContentType(confirmedHead.headers['content-type'])) {
      final confirmedGet = await _probeStreamedGet(
        confirmedUrl,
        additionalSettings,
      );
      _throwHtmlDownloadError(
        confirmedGet.htmlBody ?? '',
        confirmedGet.finalUri,
      );
    }
    if (confirmedHead.statusCode != 200) {
      throw getObtainiumHttpError(confirmedHead);
    }
    return (downloadUrl: confirmedUrl, headers: confirmedHead.headers);
  }

  /// Resolves a Drive file ID to its confirmed binary download URL and header
  /// metadata (filename, byte size, and `Last-Modified` date) without downloading
  /// the file body.
  Future<_ResolvedDriveFile> _resolveDriveFile(
    String fileId,
    Map<String, dynamic> additionalSettings, {
    String? resourceKey,
    String? fallbackFileName,
  }) async {
    var downloadUrl = _buildDownloadUrl(fileId, resourceKey: resourceKey);
    final headRes = await _sendRequest('HEAD', downloadUrl, additionalSettings);
    _ensureAccessible(headRes.request?.url, headRes.statusCode);

    Map<String, String> responseHeaders;
    // If Google still returns an HTML warning page (e.g. requiring a fresh
    // uuid token) or rejects HEAD, follow the streamed GET / warning form.
    if (headRes.statusCode == 405 ||
        (headRes.statusCode == 200 &&
            _isHtmlContentType(headRes.headers['content-type']))) {
      final confirmed = await _followWarningForm(
        downloadUrl,
        additionalSettings,
      );
      downloadUrl = confirmed.downloadUrl;
      responseHeaders = confirmed.headers;
    } else if (headRes.statusCode != 200) {
      throw getObtainiumHttpError(headRes);
    } else {
      responseHeaders = headRes.headers;
    }

    final fileName =
        _parseContentDispositionFilename(
          responseHeaders['content-disposition'],
        ) ??
        fallbackFileName ??
        '$fileId.apk';
    final contentLength = int.tryParse(responseHeaders['content-length'] ?? '');
    final sizeBytes = contentLength != null && contentLength > 0
        ? contentLength
        : null;
    final lastModified = _parseLastModified(responseHeaders['last-modified']);

    return _ResolvedDriveFile(
      downloadUrl: downloadUrl,
      fileName: fileName,
      sizeBytes: sizeBytes,
      lastModified: lastModified,
    );
  }

  /// Lists files in a public folder using `/embeddedfolderview`, which returns
  /// server-rendered `.flip-entry` HTML (unlike the JS-rendered `/drive/folders/`).
  Future<({String? folderTitle, List<_DriveFolderEntry> entries})>
  _listFolderFiles(
    String folderId,
    Map<String, dynamic> additionalSettings, {
    String? resourceKey,
  }) async {
    final folderUrl = _buildEmbeddedFolderUrl(
      folderId,
      resourceKey: resourceKey,
    );
    final res = await _sendRequest('GET', folderUrl, additionalSettings);
    _ensureAccessible(res.request?.url, res.statusCode);
    if (res.statusCode != 200) {
      throw getObtainiumHttpError(res);
    }

    final doc = parse(res.body);
    final folderTitle = doc.querySelector('title')?.text.trim();
    final seenIds = <String>{};
    final entries = <_DriveFolderEntry>[];

    void tryAddFromAnchor(String? href, String? titleText) {
      if (href == null || href.isEmpty) return;
      final resolved = (res.request?.url ?? _driveBaseUri).resolve(href);
      final fileMatch = _filePathRegExp.firstMatch(resolved.path);
      String? fileId = fileMatch?.group(1);
      if (fileId == null && _queryFilePathRegExp.hasMatch(resolved.path)) {
        final qid = resolved.queryParameters['id']?.trim();
        if (qid != null && _idRegExp.hasMatch(qid)) {
          fileId = qid;
        }
      }
      if (fileId == null || !seenIds.add(fileId)) return;
      final itemName = titleText?.trim();
      if (itemName == null || itemName.isEmpty) return;
      final itemResourceKey = resolved.queryParameters['resourcekey']?.trim();
      entries.add(
        _DriveFolderEntry(
          id: fileId,
          name: itemName,
          resourceKey: itemResourceKey != null && itemResourceKey.isNotEmpty
              ? itemResourceKey
              : null,
        ),
      );
    }

    final flipEntries = doc.querySelectorAll('.flip-entry');
    if (flipEntries.isNotEmpty) {
      for (final entry in flipEntries) {
        final anchor = entry.querySelector('a[href]');
        final title =
            entry.querySelector('.flip-entry-title')?.text ?? anchor?.text;
        tryAddFromAnchor(anchor?.attributes['href'], title);
      }
    } else {
      for (final anchor in doc.querySelectorAll('a[href]')) {
        tryAddFromAnchor(anchor.attributes['href'], anchor.text);
      }
    }

    return (
      folderTitle: folderTitle != null && folderTitle.isNotEmpty
          ? folderTitle
          : null,
      entries: entries,
    );
  }

  /// Resolves the app version according to the selected `VersionSource` (APK
  /// manifest via HTTP Range by default, with regex, release date, and pseudo
  /// fallbacks).
  Future<String> _resolveVersion({
    required String downloadUrl,
    required String fileName,
    required String wholePageString,
    required DateTime? releaseDate,
    required Map<String, dynamic> additionalSettings,
  }) async {
    final versionSource = resolveVersionSource(
      versionCapabilities,
      additionalSettings,
    );
    final requestSettings = Map<String, dynamic>.from(additionalSettings)
      ..['url'] = downloadUrl
      ..['allowInsecureRedirects'] = allowInsecureRedirects;
    final apkReqHeaders = await getRequestHeaders(
      requestSettings,
      downloadUrl,
      forAPKDownload: true,
    );
    final pseudoMethod = requestSettings['defaultPseudoVersioningMethod']
        ?.toString();

    Future<String> readPseudoVersion() async {
      if (pseudoMethod == 'ETag') {
        final etag = await checkETagHeader(
          requestSettings,
          headers: apkReqHeaders,
        );
        if (etag == null || etag.isEmpty) {
          throw NoVersionError();
        }
        return etag;
      }
      if (pseudoMethod == 'APKLinkHash') {
        return downloadUrl.hashCode.toString();
      }
      return (await checkPartialDownloadHashDynamic(
        requestSettings,
        headers: apkReqHeaders,
      )).toString();
    }

    String? version;
    var usedPseudo = false;

    if (versionSource == VersionSource.releaseDate) {
      if (releaseDate == null) {
        throw NoReleaseDateError();
      }
      version = releaseDate.microsecondsSinceEpoch.toString();
      usedPseudo = true;
    } else if (versionSource == VersionSource.regex) {
      final regex = additionalSettings['versionExtractionRegEx'] as String?;
      if (regex?.trim().isEmpty ?? true) {
        throw NoVersionError(message: tr('versionRegexNoMatch'));
      }
      try {
        version = extractVersion(
          regex,
          additionalSettings['matchGroupToUse'] as String?,
          additionalSettings['versionExtractWholePage'] == true
              ? wholePageString
              : fileName,
        );
      } on NoVersionError {
        throw NoVersionError(message: tr('versionRegexNoMatch'));
      }
      if (version == null) {
        throw NoVersionError(message: tr('versionRegexNoMatch'));
      }
      removeAutoDisabledSettingNotice(
        additionalSettings,
        extractVersionFromApkSetting,
      );
    } else if (versionSource == VersionSource.apk) {
      final fallbackActive = autoDisabledSettingNotices(
        additionalSettings,
      ).containsKey(extractVersionFromApkSetting);
      if (!fallbackActive) {
        try {
          version = await _apkVersionService.readVersion(
            downloadUrl,
            additionalSettings: requestSettings,
            headers: apkReqHeaders,
            allowVersionCode: usesVersionCodeAsInstalledVersion(
              TypedSettings(requestSettings),
            ),
          );
          additionalSettings[extractVersionFromApkSetting] = true;
          removeAutoDisabledSettingNotice(
            additionalSettings,
            extractVersionFromApkSetting,
          );
        } on ApkVersionUnsupportedException catch (e) {
          additionalSettings[extractVersionFromApkSetting] = true;
          addAutoDisabledSettingNotice(
            additionalSettings,
            extractVersionFromApkSetting,
            e.reason,
          );
          AppLogger.info(
            'APK version extraction unreadable for $downloadUrl (${e.reason})',
          );
          if (pseudoMethod == 'ETag') {
            version = e.fallbackEtagHash ?? e.fallbackPartialHash;
          } else if (pseudoMethod != 'APKLinkHash') {
            version = e.fallbackPartialHash;
          }
          if (version != null && version.isNotEmpty) {
            usedPseudo = true;
          }
        }
      }
      if (version == null) {
        version = await readPseudoVersion();
        usedPseudo = true;
      }
    } else {
      version = await readPseudoVersion();
      usedPseudo = true;
    }

    setLatestVersionIsPseudo(
      additionalSettings,
      usedPseudo || versionSource == VersionSource.releaseDate,
    );
    return version;
  }

  static final RegExp _emailRegExp = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static final RegExp _gmailSuffixRegExp = RegExp(
    r'@gmail\.com$',
    caseSensitive: false,
  );

  /// Extracts a Drive file's owner from the `itemJson` array embedded in the
  /// unauthenticated `/file/d/<ID>/view` page, stripping `@gmail.com`.
  static String? _extractOwnerFromViewHtml(String html) {
    final marker = RegExp(r'\bitemJson\s*:\s*\[').firstMatch(html);
    if (marker == null) return null;
    final start = marker.end - 1;
    var depth = 0;
    var inString = false;
    var escaped = false;
    int? end;
    for (var i = start; i < html.length; i++) {
      final ch = html.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 0x5c) {
          escaped = true;
        } else if (ch == 0x22) {
          inString = false;
        }
        continue;
      }
      if (ch == 0x22) {
        inString = true;
      } else if (ch == 0x5b) {
        depth++;
      } else if (ch == 0x5d) {
        depth--;
        if (depth == 0) {
          end = i + 1;
          break;
        }
      }
    }
    if (end == null) return null;
    try {
      final decoded = jsonDecode(html.substring(start, end));
      if (decoded is! List) return null;
      for (final item in decoded) {
        if (item is String && _emailRegExp.hasMatch(item.trim())) {
          final cleaned = item.trim().replaceFirst(_gmailSuffixRegExp, '');
          if (cleaned.isNotEmpty) return cleaned;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Best-effort owner lookup from `/file/d/<ID>/view`; skipped on update
  /// checks once `currentApp` already has a non-default author.
  Future<String> _resolveAuthor(
    String fileId,
    Map<String, dynamic> additionalSettings, {
    String? resourceKey,
    App? currentApp,
  }) async {
    final existing = currentApp?.author.trim();
    if (existing != null && existing.isNotEmpty && existing != name) {
      return existing;
    }
    final viewUrl = _driveBaseUri
        .replace(
          path: '/file/d/$fileId/view',
          queryParameters: resourceKey != null && resourceKey.isNotEmpty
              ? {'resourcekey': resourceKey}
              : null,
        )
        .toString();
    try {
      final probed = await _probeStreamedGet(viewUrl, additionalSettings);
      final owner = probed.htmlBody == null
          ? null
          : _extractOwnerFromViewHtml(probed.htmlBody!);
      if (owner != null && owner.isNotEmpty) {
        return owner;
      }
    } catch (e) {
      AppLogger.debug('Google Drive owner lookup failed for $fileId: $e');
    }
    return name;
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) => getLatestAPKDetailsWithContext(standardUrl, additionalSettings);

  @override
  Future<APKDetails> getLatestAPKDetailsWithContext(
    String standardUrl,
    Map<String, dynamic> additionalSettings, {
    App? currentApp,
  }) async {
    try {
      final target = _parseDriveTarget(standardUrl);
      if (target == null) {
        throw InvalidURLError(name)..url = standardUrl;
      }

      if (target.type == _DriveTargetType.file) {
        final resolved = await _resolveDriveFile(
          target.id,
          additionalSettings,
          resourceKey: target.resourceKey,
        );
        final version = await _resolveVersion(
          downloadUrl: resolved.downloadUrl,
          fileName: resolved.fileName,
          wholePageString: resolved.fileName,
          releaseDate: resolved.lastModified,
          additionalSettings: additionalSettings,
        );
        final author = await _resolveAuthor(
          target.id,
          additionalSettings,
          resourceKey: target.resourceKey,
          currentApp: currentApp,
        );
        final appName = _stripContainerExtension(resolved.fileName);
        return APKDetails(
          version,
          [MapEntry(resolved.fileName, resolved.downloadUrl)],
          AppNames(author, appName.isNotEmpty ? appName : tr('app')),
          releaseDate: resolved.lastModified,
          apkSizeBytes: resolved.sizeBytes,
        );
      }

      final folder = await _listFolderFiles(
        target.id,
        additionalSettings,
        resourceKey: target.resourceKey,
      );
      final includeZips = additionalSettings['includeZips'] == true;
      final includeTarballs = additionalSettings['includeTarballs'] == true;
      final installable = folder.entries
          .where(
            (e) => AppSource.isApkOrContainerFile(
              e.name,
              includeArchives: includeZips,
              includeTarballs: includeTarballs,
            ),
          )
          .toList();
      if (installable.isEmpty) {
        throw NoReleasesError(note: standardUrl);
      }
      // Natural sort puts the newest versioned APK last (Obtainium's default
      // selection); pre-filter before probing so metadata matches the chosen APK.
      installable.sort((a, b) => compareAlphaNumeric(a.name, b.name));

      final candidateUrls = installable
          .map(
            (e) => MapEntry(
              e.name,
              _buildDownloadUrl(e.id, resourceKey: e.resourceKey),
            ),
          )
          .toList();
      final byDownloadUrl = {
        for (var i = 0; i < installable.length; i++)
          candidateUrls[i].value: installable[i],
      };

      var selectedCandidates = filterApks(
        candidateUrls,
        additionalSettings['apkFilterRegEx'] as String?,
        additionalSettings['invertAPKFilter'] as bool?,
      );
      if (selectedCandidates.isEmpty) {
        throw NoAPKError()..url = standardUrl;
      }
      if (additionalSettings['autoApkFilterByArch'] == true) {
        final archFiltered = await filterApksByArch(selectedCandidates);
        if (archFiltered.isNotEmpty) {
          selectedCandidates = archFiltered;
        }
      }

      final selectedEntry = byDownloadUrl[selectedCandidates.last.value]!;
      final resolved = await _resolveDriveFile(
        selectedEntry.id,
        additionalSettings,
        resourceKey: selectedEntry.resourceKey,
        fallbackFileName: selectedEntry.name,
      );

      final updatedApkUrls = candidateUrls
          .map(
            (entry) => entry.value == selectedCandidates.last.value
                ? MapEntry(resolved.fileName, resolved.downloadUrl)
                : entry,
          )
          .toList();

      final wholeListingText = installable.map((e) => e.name).join('\n');
      final version = await _resolveVersion(
        downloadUrl: resolved.downloadUrl,
        fileName: resolved.fileName,
        wholePageString: wholeListingText,
        releaseDate: resolved.lastModified,
        additionalSettings: additionalSettings,
      );
      final author = await _resolveAuthor(
        selectedEntry.id,
        additionalSettings,
        resourceKey: selectedEntry.resourceKey,
        currentApp: currentApp,
      );

      final fallbackName = _stripContainerExtension(resolved.fileName);
      final appName =
          folder.folderTitle ??
          (fallbackName.isNotEmpty ? fallbackName : tr('app'));

      return APKDetails(
        version,
        updatedApkUrls,
        AppNames(author, appName),
        releaseDate: resolved.lastModified,
        apkSizeBytes: resolved.sizeBytes,
      );
    } catch (e) {
      rethrowOrWrapError(e);
    }
  }
}
