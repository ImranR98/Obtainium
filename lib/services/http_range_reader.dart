import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:obtainium/services/http_service.dart';
import 'package:obtainium/utils/apk_version_hash.dart';

class RangeNotSupportedException implements Exception {
  final String reason;
  final String? fallbackPartialHash;
  final String? fallbackEtagHash;

  const RangeNotSupportedException(
    this.reason, {
    this.fallbackPartialHash,
    this.fallbackEtagHash,
  });

  @override
  String toString() => 'RangeNotSupportedException: $reason';
}

class RangeProtocolException implements Exception {
  final String message;

  const RangeProtocolException(this.message);

  @override
  String toString() => 'RangeProtocolException: $message';
}

class RangeChangedException implements Exception {
  const RangeChangedException();
}

class HttpRangeReader {
  HttpRangeReader({
    required this.url,
    required this.additionalSettings,
    this.headers,
    HttpService? httpService,
  }) : _httpService = httpService ?? HttpService();

  final String url;
  final Map<String, dynamic> additionalSettings;
  final Map<String, String>? headers;
  final HttpService _httpService;

  int? _totalLength;

  int? get totalLengthOrNull => _totalLength;

  Future<int> totalLength() async {
    final existing = _totalLength;
    if (existing != null) return existing;
    await _fetch(0, 0);
    final total = _totalLength;
    if (total == null || total <= 0) {
      throw const RangeNotSupportedException('rangeUnsupported');
    }
    return total;
  }

  Future<Uint8List> readTail(int maxBytes) async {
    final total = await totalLength();
    final length = min(maxBytes, total);
    return read(total - length, total - 1);
  }

  Future<Uint8List> read(int start, int end) async {
    if (start < 0 || end < start) {
      throw const RangeProtocolException('invalid range');
    }
    final total = _totalLength;
    if (total != null && end >= total) {
      throw const RangeProtocolException('range is out of bounds');
    }
    return (await _fetch(start, end)).bytes;
  }

  Future<({Uint8List bytes, int start, int end, int? total})> _fetch(
    int start,
    int end,
  ) async {
    final requestHeaders = <String, String>{};
    headers?.forEach((key, value) {
      final lower = key.toLowerCase();
      if (lower != 'range' &&
          lower != 'accept-encoding' &&
          lower != 'if-range') {
        requestHeaders[key] = value;
      }
    });
    requestHeaders['Range'] = 'bytes=$start-$end';
    requestHeaders['Accept-Encoding'] = 'identity';
    requestHeaders['Cache-Control'] = 'no-store';
    final settings = Map<String, dynamic>.from(additionalSettings)
      ..['url'] = url;
    final responseWithUrl = await _httpService.requestStream(
      'GET',
      requestHeaders,
      settings,
    );
    final response = responseWithUrl.value;
    try {
      if (response.statusCode == 200) {
        final bytes = await readStreamPrefix(
          response.stream,
          partialApkHashByteCount,
        );
        final etag = _header(response.headers, 'etag')?.replaceAll('"', '');
        throw RangeNotSupportedException(
          'rangeUnsupported',
          fallbackPartialHash: partialApkHash(bytes),
          fallbackEtagHash: etag == null ? null : etagHash(etag),
        );
      }
      if (response.statusCode == 416) {
        throw const RangeNotSupportedException('rangeUnsupported');
      }
      if (response.statusCode != 206) {
        _throwHttpError(response);
      }
      final contentRange = _header(response.headers, 'content-range');
      if (contentRange == null) {
        throw const RangeNotSupportedException('rangeUnsupported');
      }
      final parsed = _parseContentRange(contentRange);
      if (parsed.start != start || parsed.end != end) {
        throw const RangeProtocolException('server returned a different range');
      }
      final total = parsed.total;
      if (total != null) {
        if (total <= 0 || end >= total) {
          throw const RangeProtocolException('range is out of bounds');
        }
        final previousTotal = _totalLength;
        if (previousTotal != null && previousTotal != total) {
          throw const RangeChangedException();
        }
        _totalLength = total;
      }
      final expected = end - start + 1;
      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.stream.take(expected)) {
        builder.add(chunk);
      }
      final bytes = builder.takeBytes();
      if (bytes.length != expected) {
        throw const RangeProtocolException('response body is truncated');
      }
      return (bytes: bytes, start: start, end: end, total: total);
    } finally {
      await cancelStreamedResponse(response);
    }
  }

  String? _header(Map<String, String> headers, String name) {
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == name) return entry.value;
    }
    return null;
  }

  ({int start, int end, int? total}) _parseContentRange(String value) {
    final match = RegExp(
      r'^bytes\s+(\d+)-(\d+)/(\d+|\*)$',
    ).firstMatch(value.trim());
    if (match == null) {
      throw const RangeProtocolException('invalid Content-Range header');
    }
    final start = int.tryParse(match.group(1)!);
    final end = int.tryParse(match.group(2)!);
    final total = match.group(3) == '*' ? null : int.tryParse(match.group(3)!);
    if (start == null || end == null || end < start) {
      throw const RangeProtocolException('invalid Content-Range header');
    }
    return (start: start, end: end, total: total);
  }
}

Never _throwHttpError(http.StreamedResponse response) {
  throw HttpService().getHttpError(
    http.Response(
      '',
      response.statusCode,
      headers: response.headers,
      reasonPhrase: response.reasonPhrase,
    ),
  );
}
