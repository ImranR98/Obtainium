import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/custom_errors.dart';

Response _response(int status, String body, {String? authorization}) {
  final request = Request('GET', Uri.parse('https://api.github.com/repos/a/b'));
  if (authorization != null) {
    request.headers[HttpHeaders.authorizationHeader] = authorization;
  }
  return Response(body, status, request: request);
}

class _FakeGitHub extends GitHub {
  final List<Response> responses;
  final List<bool> skipAuthCalls = [];

  _FakeGitHub(this.responses);

  @override
  Future<Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Object? postBody,
    Map<String, String>? headers,
  }) async {
    skipAuthCalls.add(additionalSettings['skipAuth'] == true);
    return responses[skipAuthCalls.length - 1];
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('githubErrorCheck 401 handling', () {
    const badCredentials = '{"message":"Bad credentials"}';

    test('explains an invalid token when one was sent', () {
      expect(
        () => GitHub().githubErrorCheck(
          _response(401, badCredentials, authorization: 'Token abc'),
        ),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.toString(),
            'message',
            contains('githubTokenInvalid'),
          ),
        ),
      );
    });

    test('keeps the GitHub message when no token was sent', () {
      expect(
        () => GitHub().githubErrorCheck(_response(401, badCredentials)),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.toString(),
            'message',
            contains('Bad credentials'),
          ),
        ),
      );
    });

    test('keeps the GitHub message for a 403 with a token', () {
      expect(
        () => GitHub().githubErrorCheck(
          _response(
            403,
            '{"message":"Resource not accessible by personal access token"}',
            authorization: 'Token abc',
          ),
        ),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.toString(),
            'message',
            contains('Resource not accessible'),
          ),
        ),
      );
    });
  });

  group('sourceRequestWithAuthFallback', () {
    test('throws githubTokenInvalid on an authed 401 without retrying', () {
      final gh = _FakeGitHub([
        _response(
          401,
          '{"message":"Bad credentials"}',
          authorization: 'Token abc',
        ),
        _response(403, '{"message":"API rate limit exceeded"}'),
      ]);
      expect(
        () => gh.sourceRequestWithAuthFallback('https://x', {}),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.toString(),
            'message',
            contains('githubTokenInvalid'),
          ),
        ),
      );
      expect(gh.skipAuthCalls, [false]);
    });

    test(
      'still retries without the token on a 403 token access error',
      () async {
        final gh = _FakeGitHub([
          _response(
            403,
            '{"message":"Resource not accessible by personal access token"}',
            authorization: 'Token abc',
          ),
          _response(200, '{}'),
        ]);
        final res = await gh.sourceRequestWithAuthFallback('https://x', {});
        expect(res.statusCode, 200);
        expect(gh.skipAuthCalls, [false, true]);
      },
    );
  });
}
