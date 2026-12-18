import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class SocksProxyConfig {
  const SocksProxyConfig({
    required this.host,
    required this.port,
    this.username = '',
    this.password = '',
  });

  final String host;
  final int port;
  final String username;
  final String password;

  bool get isValid => host.trim().isNotEmpty && port > 0 && port < 65536;

  bool get hasCredentials => username.isNotEmpty || password.isNotEmpty;

  @override
  bool operator ==(Object other) =>
      other is SocksProxyConfig &&
      other.host == host &&
      other.port == port &&
      other.username == username &&
      other.password == password;

  @override
  int get hashCode => Object.hash(host, port, username, password);
}

class SocksProxyException extends SocketException {
  const SocksProxyException(super.message);
}

typedef SocksConnectionFactory =
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    );

SocksConnectionFactory socksConnectionFactory(
  SocksProxyConfig proxy, {
  SecurityContext? context,
  bool Function(X509Certificate certificate, String host, int port)?
  onBadCertificate,
}) {
  return (Uri url, String? proxyHost, int? proxyPort) async {
    final host = url.host;
    final port = url.port;
    Socket? tunnel;
    var cancelled = false;
    Future<Socket> connect() async {
      final socket = await socks5Connect(proxy, host, port);
      tunnel = socket;
      if (cancelled) {
        socket.destroy();
        throw const SocksProxyException('Connection cancelled');
      }
      if (url.scheme != 'https') return socket;
      return SecureSocket.secure(
        socket is _HandshakenSocket ? socket.inner : socket,
        host: host,
        context: context,
        onBadCertificate: onBadCertificate == null
            ? null
            : (certificate) => onBadCertificate(certificate, host, port),
      );
    }

    return ConnectionTask.fromSocket(connect(), () {
      cancelled = true;
      tunnel?.destroy();
    });
  };
}

Future<Socket> socks5Connect(
  SocksProxyConfig proxy,
  String host,
  int port,
) async {
  if (!proxy.isValid) {
    throw const SocksProxyException('Invalid SOCKS5 proxy settings');
  }
  final socket = await Socket.connect(proxy.host.trim(), proxy.port);
  unawaited(socket.done.then<void>((_) {}, onError: (_) {}));
  final reader = _SocksReader(socket);
  try {
    socket.add(
      proxy.hasCredentials
          ? const [0x05, 0x02, 0x00, 0x02]
          : const [0x05, 0x01, 0x00],
    );
    final method = await reader.read(2);
    if (method[0] != 0x05) {
      throw const SocksProxyException('Not a SOCKS5 proxy');
    }
    if (method[1] == 0x02) {
      final user = utf8.encode(proxy.username);
      final pass = utf8.encode(proxy.password);
      if (user.length > 255 || pass.length > 255) {
        throw const SocksProxyException('SOCKS5 credentials are too long');
      }
      socket.add([0x01, user.length, ...user, pass.length, ...pass]);
      final auth = await reader.read(2);
      if (auth[1] != 0x00) {
        throw const SocksProxyException(
          'SOCKS5 proxy rejected the credentials',
        );
      }
    } else if (method[1] != 0x00) {
      throw const SocksProxyException(
        'SOCKS5 proxy accepts no supported authentication method',
      );
    }
    socket.add([0x05, 0x01, 0x00, ..._address(host), port >> 8, port & 0xff]);
    final reply = await reader.read(4);
    if (reply[1] != 0x00) {
      throw SocksProxyException(_replyMessage(reply[1]));
    }
    switch (reply[3]) {
      case 0x01:
        await reader.read(4 + 2);
      case 0x04:
        await reader.read(16 + 2);
      case 0x03:
        final length = await reader.read(1);
        await reader.read(length[0] + 2);
      default:
        throw const SocksProxyException('Malformed SOCKS5 reply');
    }
    return reader.release();
  } catch (_) {
    await reader.cancel();
    socket.destroy();
    rethrow;
  }
}

List<int> _address(String host) {
  final ip = InternetAddress.tryParse(host);
  if (ip != null) {
    return [
      ip.type == InternetAddressType.IPv6 ? 0x04 : 0x01,
      ...ip.rawAddress,
    ];
  }
  final name = utf8.encode(host);
  if (name.isEmpty || name.length > 255) {
    throw SocksProxyException('Invalid host name: $host');
  }
  return [0x03, name.length, ...name];
}

String _replyMessage(int code) => switch (code) {
  0x01 => 'SOCKS5 proxy: general failure',
  0x02 => 'SOCKS5 proxy: connection not allowed by ruleset',
  0x03 => 'SOCKS5 proxy: network unreachable',
  0x04 => 'SOCKS5 proxy: host unreachable',
  0x05 => 'SOCKS5 proxy: connection refused',
  0x06 => 'SOCKS5 proxy: TTL expired',
  0x07 => 'SOCKS5 proxy: command not supported',
  0x08 => 'SOCKS5 proxy: address type not supported',
  _ => 'SOCKS5 proxy: error $code',
};

class _SocksReader {
  _SocksReader(this._socket) {
    _subscription = _socket.listen(_onData, onError: _onError, onDone: _onDone);
  }

  final Socket _socket;
  late final StreamSubscription<Uint8List> _subscription;
  final BytesBuilder _buffer = BytesBuilder(copy: false);
  Completer<void>? _waiting;
  Object? _error;
  bool _done = false;

  void _onData(Uint8List data) {
    _buffer.add(data);
    _wake();
  }

  void _onError(Object error) {
    _error = error;
    _wake();
  }

  void _onDone() {
    _done = true;
    _wake();
  }

  void _wake() {
    final waiting = _waiting;
    _waiting = null;
    waiting?.complete();
  }

  Future<Uint8List> read(int count) async {
    while (_buffer.length < count) {
      if (_error != null) throw _error!;
      if (_done) {
        throw const SocksProxyException('SOCKS5 proxy closed the connection');
      }
      _waiting = Completer<void>();
      await _waiting!.future;
    }
    final all = _buffer.takeBytes();
    _buffer.add(Uint8List.sublistView(all, count));
    return Uint8List.sublistView(all, 0, count);
  }

  Socket release() {
    if (_buffer.isNotEmpty) {
      throw const SocksProxyException('Unexpected data from SOCKS5 proxy');
    }
    _subscription.pause();
    return _HandshakenSocket(_socket, _subscription);
  }

  Future<void> cancel() => _subscription.cancel();
}

class _HandshakenSocket extends Stream<Uint8List> implements Socket {
  _HandshakenSocket(this._socket, this._subscription);

  final Socket _socket;
  final StreamSubscription<Uint8List> _subscription;
  bool _listened = false;

  Socket get inner => _socket;

  @override
  StreamSubscription<Uint8List> listen(
    void Function(Uint8List event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    if (_listened) throw StateError('Stream has already been listened to');
    _listened = true;
    _subscription
      ..onData(onData)
      ..onError(onError)
      ..onDone(onDone)
      ..resume();
    return _subscription;
  }

  @override
  Encoding get encoding => _socket.encoding;

  @override
  set encoding(Encoding value) => _socket.encoding = value;

  @override
  void add(List<int> data) => _socket.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _socket.addError(error, stackTrace);

  @override
  Future addStream(Stream<List<int>> stream) => _socket.addStream(stream);

  @override
  Future close() => _socket.close();

  @override
  Future get done => _socket.done;

  @override
  Future flush() => _socket.flush();

  @override
  void write(Object? object) => _socket.write(object);

  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      _socket.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _socket.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _socket.writeln(object);

  @override
  InternetAddress get address => _socket.address;

  @override
  int get port => _socket.port;

  @override
  InternetAddress get remoteAddress => _socket.remoteAddress;

  @override
  int get remotePort => _socket.remotePort;

  @override
  bool setOption(SocketOption option, bool enabled) =>
      _socket.setOption(option, enabled);

  @override
  Uint8List getRawOption(RawSocketOption option) =>
      _socket.getRawOption(option);

  @override
  void setRawOption(RawSocketOption option) => _socket.setRawOption(option);

  @override
  void destroy() => _socket.destroy();
}
