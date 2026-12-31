import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/services/http_service.dart';

void main() {
  HttpService serviceFor(MockClient client) =>
      HttpService(clientFactory: (_) async => client);

  Map<String, dynamic> settings(String url, {bool allowInsecure = false}) => {
    'url': url,
    'allowInsecure': allowInsecure,
  };

  group('update request cache', () {
    const url = 'https://api.github.com/repos/owner/repo/releases?per_page=100';

    test('shares concurrent and later GETs only within a batch', () async {
      var requests = 0;
      final release = Completer<void>();
      final service = serviceFor(
        MockClient((_) async {
          requests++;
          await release.future;
          return http.Response('[{"assets": ["a.apk", "b.apk"]}]', 200);
        }),
      );
      Future<http.Response> fetch({bool share = true}) => service.request(
        'GET',
        null,
        settings(url),
        shareWithinUpdateBatch: share,
      );

      await HttpService.withUpdateRequestCache(() async {
        final first = fetch();
        final second = fetch();
        release.complete();
        final responses = await Future.wait([first, second]);
        expect(requests, 1);
        final firstAssets = jsonDecode(responses[0].body)[0]['assets'] as List;
        firstAssets.removeLast();
        final secondAssets = jsonDecode(responses[1].body)[0]['assets'] as List;
        expect(secondAssets, ['a.apk', 'b.apk']);
        expect((await fetch()).body, responses[0].body);
        expect(requests, 1);
        await fetch(share: false);
        expect(requests, 2);
      });
      await HttpService.withUpdateRequestCache(() => fetch());
      expect(requests, 3);
      await fetch();
      await fetch();
      expect(requests, 5);
    });

    test('separates endpoints, credentials and security settings', () async {
      var requests = 0;
      final service = serviceFor(
        MockClient((_) async {
          requests++;
          return http.Response('[]', 200);
        }),
      );
      Future<http.Response> fetch({
        String endpoint = url,
        Map<String, String>? headers,
        bool followRedirects = true,
        bool insecure = false,
        bool insecureRedirects = false,
        bool pinning = false,
      }) => service.request(
        'GET',
        headers,
        {
          ...settings(endpoint, allowInsecure: insecure),
          'allowInsecureRedirects': insecureRedirects,
          'enableCertificatePinning': pinning,
        },
        followRedirects: followRedirects,
        shareWithinUpdateBatch: true,
      );

      await HttpService.withUpdateRequestCache(() async {
        await fetch();
        await fetch(headers: {'authorization': 'Token a', 'accept': 'json'});
        await fetch(headers: {'accept': 'json', 'authorization': 'Token a'});
        await fetch(headers: {'authorization': 'Token b', 'accept': 'json'});
        await fetch(endpoint: '$url&page=2');
        await fetch(endpoint: 'https://proxy.example/$url');
        await fetch(followRedirects: false);
        await fetch(insecure: true);
        await fetch(insecureRedirects: true);
        await fetch(pinning: true);
        expect(requests, 9);
      });
    });

    test('evicts transport failures so retries can make a new GET', () async {
      var requests = 0;
      final service = serviceFor(
        MockClient((_) async {
          if (++requests == 1) throw http.ClientException('offline');
          return http.Response('[]', 200);
        }),
      );
      Future<http.Response> fetch() => service.request(
        'GET',
        null,
        settings(url),
        shareWithinUpdateBatch: true,
      );

      await HttpService.withUpdateRequestCache(() async {
        await expectLater(fetch(), throwsA(isA<http.ClientException>()));
        expect((await fetch()).statusCode, 200);
        expect((await fetch()).statusCode, 200);
        expect(requests, 2);
      });
    });
  });

  group('HttpService redirects', () {
    test('follows same-origin redirects and forwards cookies', () async {
      final seen = <http.Request>[];
      final client = MockClient((request) async {
        seen.add(request);
        if (request.url.path == '/start') {
          return http.Response(
            '',
            302,
            headers: {
              'location': '/final',
              'set-cookie': 'session=abc; Path=/',
            },
          );
        }
        return http.Response('ok', 200);
      });
      final service = serviceFor(client);

      final response = await service.request('GET', {
        'X-Api-Key': 'secret',
        'Accept': 'application/json',
      }, settings('https://origin.example/start'));

      expect(response.statusCode, 200);
      expect(response.request?.url, Uri.parse('https://origin.example/final'));
      expect(seen, hasLength(2));
      expect(seen.last.headers['x-api-key'], 'secret');
      expect(seen.last.headers['accept'], 'application/json');
      expect(seen.last.headers['cookie'], 'session=abc');
    });

    test(
      'strips caller headers and cookies on cross-origin redirects',
      () async {
        final seen = <http.Request>[];
        final client = MockClient((request) async {
          seen.add(request);
          if (request.url.host == 'origin.example') {
            return http.Response(
              '',
              302,
              headers: {
                'location': 'https://other.example/final',
                'set-cookie': 'session=abc; Path=/',
              },
            );
          }
          return http.Response('ok', 200);
        });
        final service = serviceFor(client);

        await service.request('GET', {
          'X-Api-Key': 'secret',
          'Accept': 'application/json',
        }, settings('https://origin.example/start'));

        expect(seen, hasLength(2));
        expect(seen.last.headers['x-api-key'], isNull);
        expect(seen.last.headers['cookie'], isNull);
        expect(seen.last.headers['accept'], 'application/json');
      },
    );

    test('refuses an HTTPS to HTTP redirect', () async {
      final client = MockClient(
        (_) async => http.Response(
          '',
          302,
          headers: {'location': 'http://origin.example/final'},
        ),
      );
      final service = serviceFor(client);

      await expectLater(
        service.request('GET', null, settings('https://origin.example/start')),
        throwsA(isA<ObtainiumError>()),
      );
    });

    test('stops after the redirect limit', () async {
      final client = MockClient(
        (request) async => http.Response(
          '',
          302,
          headers: {
            'location':
                '${request.url.path}?n=${request.url.queryParameters['n'] ?? '0'}',
          },
        ),
      );
      final service = serviceFor(client);

      await expectLater(
        service.request('GET', null, settings('https://origin.example/loop')),
        throwsA(isA<ObtainiumError>()),
      );
    });

    test('returns the redirect response when redirects are disabled', () async {
      final client = MockClient(
        (_) async => http.Response('', 302, headers: {'location': '/final'}),
      );
      final service = serviceFor(client);

      final result = await service.requestStream(
        'GET',
        null,
        settings('https://origin.example/start'),
        followRedirects: false,
      );

      expect(result.value.statusCode, 302);
      expect(result.key, Uri.parse('https://origin.example/start'));
    });
  });

  test('encodes map bodies as JSON', () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return http.Response('ok', 200);
    });
    final service = serviceFor(client);

    await service.request(
      'POST',
      null,
      settings('https://origin.example/start'),
      postBody: {'a': 1},
    );

    expect(seen.headers['content-type'], startsWith('application/json'));
    expect(jsonDecode(seen.body), {'a': 1});
  });

  group('Cronet selection', () {
    bool canUse({
      bool isAndroid = true,
      bool androidCertStoreEnabled = true,
      bool execmemRestricted = false,
      bool cronetUnavailable = false,
    }) {
      return HttpService.shouldUseCronet(
        isAndroid: isAndroid,
        androidCertStoreEnabled: androidCertStoreEnabled,
        execmemRestricted: execmemRestricted,
        cronetUnavailable: cronetUnavailable,
      );
    }

    test('requires Android, the setting and a usable DCL state', () {
      expect(canUse(), isTrue);
      expect(canUse(isAndroid: false), isFalse);
      expect(canUse(androidCertStoreEnabled: false), isFalse);
      expect(canUse(execmemRestricted: true), isFalse);
      expect(canUse(cronetUnavailable: true), isFalse);
    });
  });

  group('HttpService error mapping', () {
    test('maps 404 to NoReleasesError', () {
      final error = HttpService().getHttpError(http.Response('', 404));
      expect(error, isA<NoReleasesError>());
    });

    test('maps 429 with Retry-After to RateLimitError', () {
      final error = HttpService().getHttpError(
        http.Response('', 429, headers: {'retry-after': '120'}),
      );
      expect(error, isA<RateLimitError>());
      expect((error as RateLimitError).remainingMinutes, 2);
    });

    test('maps 403 with a rate limit signal to RateLimitError', () {
      final responses = [
        http.Response('', 403, headers: {'retry-after': '120'}),
        http.Response('', 403, headers: {'x-ratelimit-remaining': '0'}),
        http.Response('', 403, headers: {'ratelimit-remaining': '0'}),
        http.Response(
          '{"message":"You have exceeded a secondary rate limit."}',
          403,
        ),
      ];
      final minutes = responses
          .map((res) => HttpService().getHttpError(res))
          .map((error) => (error as RateLimitError).remainingMinutes);
      expect(minutes, [2, 1, 1, 1]);
    });

    test('does not report other 403 responses as a rate limit', () {
      final error = HttpService().getHttpError(
        http.Response(
          '{"message":"403 Forbidden"}',
          403,
          reasonPhrase: 'Forbidden',
          headers: {'ratelimit-remaining': '1999'},
        ),
      );
      expect(error, isNot(isA<RateLimitError>()));
      expect(error.code, 'HTTP_ERROR');
      expect(error.message, 'Forbidden');
    });

    test('maps other statuses to a generic HTTP error', () {
      final error = HttpService().getHttpError(http.Response('', 500));
      expect(error.code, 'HTTP_ERROR');
    });
  });
}
