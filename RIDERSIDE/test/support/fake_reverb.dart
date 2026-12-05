import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A loopback stand-in for Laravel Reverb: WebSocket handshake, subscriptions
/// and the channel auth endpoint, speaking the same Pusher protocol (including
/// event data sent as a JSON string).
class FakeReverb {
  late HttpServer _server;
  WebSocket? _socket;
  int _sockets = 0;

  final subscribed = <String>[];
  final unsubscribed = <String>[];
  final authTokens = <String>[];
  bool refuseAuth = false;

  int get port => _server.port;
  int get connections => _sockets;
  int openSockets = 0;

  Map<String, dynamic> get config => {
    'enabled': true,
    'key': 'test-key',
    'host': '127.0.0.1',
    'port': port,
    'scheme': 'http',
    'use_tls': false,
    'auth_endpoint': 'http://127.0.0.1:$port/auth',
  };

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> _handle(HttpRequest request) async {
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      authTokens.add(request.headers.value('authorization') ?? '');
      await utf8.decoder.bind(request).join();
      request.response.statusCode = refuseAuth ? 403 : 200;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'auth': 'test-key:signature'}));
      await request.response.close();
      return;
    }

    final socket = await WebSocketTransformer.upgrade(request);
    _socket = socket;
    final id = ++_sockets;
    openSockets++;
    socket.listen(onDone: () => openSockets--, (raw) {
      final message = jsonDecode(raw as String) as Map<String, dynamic>;
      final channel = (message['data'] as Map?)?['channel'] as String?;
      if (message['event'] == 'pusher:subscribe' && channel != null) {
        subscribed.add(channel);
        _send(socket, {
          'event': 'pusher_internal:subscription_succeeded',
          'channel': channel,
          'data': '{}',
        });
      }
      if (message['event'] == 'pusher:unsubscribe' && channel != null) {
        unsubscribed.add(channel);
      }
    });
    // Real servers answer a moment after the socket opens.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    _send(socket, {
      'event': 'pusher:connection_established',
      'data': jsonEncode({'socket_id': '$id.1', 'activity_timeout': 30}),
    });
  }

  void _send(WebSocket socket, Map<String, dynamic> message) {
    if (socket.readyState == WebSocket.open) socket.add(jsonEncode(message));
  }

  void push(String channel, String event, Map<String, dynamic> data) => _send(
    _socket!,
    {'event': event, 'channel': channel, 'data': jsonEncode(data)},
  );

  /// The network drops the connection.
  Future<void> drop() async => _socket?.close();

  Future<void> stop() async {
    await _socket?.close();
    await _server.close(force: true);
  }
}

/// Waits for [condition] instead of guessing how long the network takes.
Future<void> until(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('condition not met', timeout);
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}
