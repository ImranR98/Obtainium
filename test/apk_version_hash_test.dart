import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/utils/apk_version_hash.dart';

class _ChunkedRangeServer {
  _ChunkedRangeServer._(this._server);

  final HttpServer _server;
  int _requestCount = 0;

  static Future<_ChunkedRangeServer> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final result = _ChunkedRangeServer._(server);
    server.listen(result._handle);
    return result;
  }

  String get url => 'http://127.0.0.1:${_server.port}/app.apk';

  Future<void> _handle(HttpRequest request) async {
    final range = request.headers.value(HttpHeaders.rangeHeader);
    final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range ?? '');
    final start = int.parse(match!.group(1)!);
    final end = int.parse(match.group(2)!);
    final body = List<int>.generate(4096, (i) => i % 256);
    final slice = body.sublist(start, end + 1);
    final response = request.response
      ..statusCode = HttpStatus.partialContent
      ..headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${body.length}',
      )
      ..contentLength = slice.length;
    _requestCount++;
    if (_requestCount.isEven) {
      const chunkSize = 37;
      for (var i = 0; i < slice.length; i += chunkSize) {
        response.add(
          slice.sublist(
            i,
            i + chunkSize > slice.length ? slice.length : i + chunkSize,
          ),
        );
        await response.flush();
      }
    } else {
      response.add(slice);
    }
    await response.close();
  }

  Future<void> close() => _server.close(force: true);
}

void main() {
  final sampleBytes = List<int>.generate(1025, (i) => i % 256);

  group('partialApkHash', () {
    test('keeps the existing single-chunk hash value', () {
      expect(partialApkHash(sampleBytes), '1553c454');
    });

    test('is independent of stream chunk boundaries', () async {
      final oneChunk = await readStreamPrefix(
        Stream<List<int>>.value(sampleBytes),
        partialApkHashByteCount,
      );
      final split = await readStreamPrefix(
        Stream<List<int>>.fromIterable([
          sampleBytes.sublist(0, 1),
          sampleBytes.sublist(1, 700),
          sampleBytes.sublist(700, 1024),
          sampleBytes.sublist(1024),
        ]),
        partialApkHashByteCount,
      );
      expect(partialApkHash(oneChunk), partialApkHash(split));
    });

    test(
      'reads only the requested byte count across arbitrary chunks',
      () async {
        final data = List<int>.generate(5000, (i) => i % 256);
        final prefix = await readStreamPrefix(
          Stream<List<int>>.fromIterable([
            data.sublist(0, 10),
            data.sublist(10, 2000),
            data.sublist(2000),
          ]),
          partialApkHashByteCount,
        );
        expect(prefix, equals(data.sublist(0, partialApkHashByteCount)));
      },
    );

    test('dynamic hash is stable across different response chunking', () async {
      final server = await _ChunkedRangeServer.start();
      addTearDown(server.close);
      final settings = {'url': server.url, 'allowInsecure': true};
      final first = await checkPartialDownloadHashDynamic(settings);
      final second = await checkPartialDownloadHashDynamic(settings);
      expect(first, second);
      expect(first, partialApkHash(sampleBytes));
    });
  });
}
