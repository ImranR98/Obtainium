import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/services/http_service.dart';
import 'package:obtainium/services/socks_proxy.dart';

class _ConnectRequest {
  _ConnectRequest(this.addressType, this.host, this.port);

  final int addressType;
  final String host;
  final int port;
}

class _FakeSocksProxy {
  _FakeSocksProxy({this.username, this.password, this.reply = 0x00});

  final String? username;
  final String? password;
  final int reply;
  late final ServerSocket _server;
  final requests = <_ConnectRequest>[];
  final credentials = <String>[];
  final tunnelled = <List<int>>[];
  int targetPort = 0;

  int get port => _server.port;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((client) => unawaited(_handle(client)));
  }

  Future<void> close() => _server.close();

  Future<void> _handle(Socket client) async {
    final input = StreamIterator<List<int>>(client);
    final buffer = <int>[];
    Future<List<int>> take(int count) async {
      while (buffer.length < count) {
        if (!await input.moveNext()) throw const SocketException('closed');
        buffer.addAll(input.current);
      }
      final out = buffer.sublist(0, count);
      buffer.removeRange(0, count);
      return out;
    }

    try {
      final greeting = await take(2);
      final methods = await take(greeting[1]);
      final wantsAuth = username != null;
      if (wantsAuth && !methods.contains(0x02)) {
        client.add([0x05, 0xff]);
        await client.close();
        return;
      }
      client.add([0x05, wantsAuth ? 0x02 : 0x00]);
      if (wantsAuth) {
        await take(1);
        final user = utf8.decode(await take((await take(1))[0]));
        final pass = utf8.decode(await take((await take(1))[0]));
        credentials.add('$user:$pass');
        final ok = user == username && pass == password;
        client.add([0x01, ok ? 0x00 : 0x01]);
        if (!ok) {
          await client.close();
          return;
        }
      }
      final head = await take(4);
      String host;
      switch (head[3]) {
        case 0x03:
          host = utf8.decode(await take((await take(1))[0]));
        case 0x01:
          host = InternetAddress.fromRawAddress(
            Uint8List.fromList(await take(4)),
          ).address;
        default:
          host = InternetAddress.fromRawAddress(
            Uint8List.fromList(await take(16)),
          ).address;
      }
      final portBytes = await take(2);
      requests.add(
        _ConnectRequest(head[3], host, (portBytes[0] << 8) | portBytes[1]),
      );
      client.add([0x05, reply, 0x00, 0x01, 127, 0, 0, 1, 0, 0]);
      if (reply != 0x00) {
        await client.close();
        return;
      }
      if (targetPort == 0) {
        final first = buffer.isNotEmpty
            ? List<int>.from(buffer)
            : (await input.moveNext() ? input.current : <int>[]);
        tunnelled.add(first);
        client.destroy();
        return;
      }
      final upstream = await Socket.connect(
        InternetAddress.loopbackIPv4,
        targetPort,
      );
      if (buffer.isNotEmpty) upstream.add(buffer);
      upstream.listen(
        client.add,
        onDone: () => client.destroy(),
        onError: (_) => client.destroy(),
      );
      while (await input.moveNext()) {
        upstream.add(input.current);
      }
      upstream.destroy();
    } catch (_) {
      client.destroy();
    }
  }
}

void main() {
  late HttpServer target;
  late List<HttpRequest> received;

  setUp(() async {
    received = [];
    target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    target.listen((request) {
      received.add(request);
      request.response
        ..write('ok ${request.headers.host}')
        ..close();
    });
  });

  tearDown(() async {
    HttpService.setSocksProxy(null);
    await target.close(force: true);
  });

  Map<String, dynamic> settings(String url) => {'url': url};

  test('sends the host name to the proxy instead of resolving it', () async {
    final proxy = _FakeSocksProxy();
    await proxy.start();
    proxy.targetPort = target.port;
    HttpService.setSocksProxy(
      SocksProxyConfig(host: '127.0.0.1', port: proxy.port),
    );

    final response = await HttpService().request(
      'GET',
      null,
      settings('http://socks-test.invalid:${target.port}/check'),
    );

    expect(response.statusCode, 200);
    expect(response.body, 'ok socks-test.invalid');
    expect(proxy.requests, hasLength(1));
    expect(proxy.requests.single.addressType, 0x03);
    expect(proxy.requests.single.host, 'socks-test.invalid');
    expect(proxy.requests.single.port, target.port);
    await proxy.close();
  });

  test('starts TLS inside the tunnel for the requested host', () async {
    final proxy = _FakeSocksProxy();
    await proxy.start();
    HttpService.setSocksProxy(
      SocksProxyConfig(host: '127.0.0.1', port: proxy.port),
    );

    await expectLater(
      HttpService().request(
        'GET',
        null,
        settings('https://socks-test.invalid/check'),
      ),
      throwsA(anything),
    );

    expect(proxy.requests.single.addressType, 0x03);
    expect(proxy.requests.single.host, 'socks-test.invalid');
    expect(proxy.requests.single.port, 443);
    final hello = proxy.tunnelled.single;
    expect(hello.first, 0x16);
    expect(latin1.decode(hello), contains('socks-test.invalid'));
    await proxy.close();
  });

  test('passes IP literals as addresses', () async {
    final proxy = _FakeSocksProxy();
    await proxy.start();
    proxy.targetPort = target.port;
    HttpService.setSocksProxy(
      SocksProxyConfig(host: '127.0.0.1', port: proxy.port),
    );

    await HttpService().request(
      'GET',
      null,
      settings('http://127.0.0.1:${target.port}/'),
    );

    expect(proxy.requests.single.addressType, 0x01);
    expect(proxy.requests.single.host, '127.0.0.1');
    await proxy.close();
  });

  test('authenticates with a username and password', () async {
    final proxy = _FakeSocksProxy(username: 'user', password: 'secret');
    await proxy.start();
    proxy.targetPort = target.port;
    HttpService.setSocksProxy(
      SocksProxyConfig(
        host: '127.0.0.1',
        port: proxy.port,
        username: 'user',
        password: 'secret',
      ),
    );

    final response = await HttpService().request(
      'GET',
      null,
      settings('http://socks-test.invalid:${target.port}/'),
    );

    expect(response.statusCode, 200);
    expect(proxy.credentials, ['user:secret']);
    await proxy.close();
  });

  test('fails when the proxy rejects the credentials', () async {
    final proxy = _FakeSocksProxy(username: 'user', password: 'secret');
    await proxy.start();
    proxy.targetPort = target.port;
    HttpService.setSocksProxy(
      SocksProxyConfig(
        host: '127.0.0.1',
        port: proxy.port,
        username: 'user',
        password: 'wrong',
      ),
    );

    await expectLater(
      HttpService().request(
        'GET',
        null,
        settings('http://127.0.0.1:${target.port}/'),
      ),
      throwsA(isA<SocketException>()),
    );
    expect(received, isEmpty);
    await proxy.close();
  });

  test('fails when the proxy refuses the connection', () async {
    final proxy = _FakeSocksProxy(reply: 0x05);
    await proxy.start();
    proxy.targetPort = target.port;
    HttpService.setSocksProxy(
      SocksProxyConfig(host: '127.0.0.1', port: proxy.port),
    );

    await expectLater(
      HttpService().request(
        'GET',
        null,
        settings('http://127.0.0.1:${target.port}/'),
      ),
      throwsA(isA<SocketException>()),
    );
    expect(received, isEmpty);
    await proxy.close();
  });

  test(
    'a proxy that resets the connection fails the request and nothing else',
    () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((client) {
        client.listen((_) {
          client.setRawOption(
            RawSocketOption(
              RawSocketOption.levelSocket,
              13,
              Uint8List.fromList([1, 0, 0, 0, 0, 0, 0, 0]),
            ),
          );
          client.destroy();
        });
      });
      HttpService.setSocksProxy(
        SocksProxyConfig(host: '127.0.0.1', port: server.port),
      );
      final uncaught = <Object>[];
      final failed = Completer<Object>();

      runZonedGuarded(() {
        HttpService()
            .request('GET', null, settings('http://127.0.0.1:${target.port}/'))
            .then(
              (_) => failed.complete('no error'),
              onError: (Object e) => failed.complete(e),
            );
      }, (error, _) => uncaught.add(error));

      expect(await failed.future, isA<Exception>());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(uncaught, isEmpty);
      expect(received, isEmpty);
      await server.close();
    },
    skip: !Platform.isLinux,
  );

  test('never falls back to a direct connection', () async {
    final unused = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final deadPort = unused.port;
    await unused.close();
    HttpService.setSocksProxy(
      SocksProxyConfig(host: '127.0.0.1', port: deadPort),
    );

    await expectLater(
      HttpService().request(
        'GET',
        null,
        settings('http://127.0.0.1:${target.port}/'),
      ),
      throwsA(isA<SocketException>()),
    );
    expect(received, isEmpty);
  });

  test('refuses to send requests with incomplete proxy settings', () async {
    HttpService.setSocksProxy(const SocksProxyConfig(host: ' ', port: 9050));

    await expectLater(
      HttpService().request(
        'GET',
        null,
        settings('http://127.0.0.1:${target.port}/'),
      ),
      throwsA(isA<ObtainiumError>()),
    );
    expect(received, isEmpty);
  });

  test('connects directly when the proxy is off', () async {
    HttpService.setSocksProxy(null);

    final response = await HttpService().request(
      'GET',
      null,
      settings('http://127.0.0.1:${target.port}/'),
    );

    expect(response.statusCode, 200);
    expect(received, hasLength(1));
  });
}
