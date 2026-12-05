import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';
import 'package:pusher_reverb_flutter/pusher_reverb_flutter.dart';

import '../../data/data_source/realtime_remote_datasource.dart';
import '../di/local_storage_service.dart';

typedef ChatWebSocketEventHandler = void Function(
  String eventName,
  Map<String, dynamic> payload,
);

class _Wanted {
  _Wanted(this.events);
  final List<String> events;
  int holders = 1;
}

/// The app's single Laravel Reverb connection: orders, notifications and chat.
///
/// Callers say which channels they need; this keeps them joined across
/// reconnects, hands out decoded payloads, drops duplicate or outdated order
/// events and asks listeners to resynchronise after a gap.
@lazySingleton
class ChatWebSocketService {
  ChatWebSocketService(
    RealtimeRemoteDataSource realtimeDs,
    LocalStorageService localStorage,
  ) : this.withSources(
        loadConfig: realtimeDs.fetchConfig,
        loadToken: () async => localStorage.token,
      );

  ChatWebSocketService.withSources({
    required Future<Map<String, dynamic>> Function() loadConfig,
    required Future<String?> Function() loadToken,
    this.connectTimeout = const Duration(seconds: 8),
    this.resyncDelay = const Duration(seconds: 1),
  }) : _loadConfig = loadConfig,
       _loadToken = loadToken;

  static const _userEvents = [
    'order.status.updated',
    'order.driver.assigned',
    'chat.message.sent',
    'notification.sent',
  ];

  final Future<Map<String, dynamic>> Function() _loadConfig;
  final Future<String?> Function() _loadToken;
  final Duration connectTimeout;

  /// Time given to the channels to rejoin before listeners refetch.
  final Duration resyncDelay;

  ReverbClient? _client;
  bool _started = false;
  bool _connected = false;
  bool _wasConnected = false;
  int? _userId;
  Future<bool>? _connecting;
  Completer<void>? _handshake;
  Timer? _resyncTimer;

  final Set<ChatWebSocketEventHandler> _handlers = {};
  final Set<VoidCallback> _resyncListeners = {};
  final Map<String, _Wanted> _wanted = {};
  final Map<String, PrivateChannel> _joined = {};
  final Map<String, int> _orderVersions = {};

  bool get isConnected => _connected;

  /// Connected, and the server accepted every channel we need.
  bool get isLive =>
      _connected &&
      _wanted.isNotEmpty &&
      _wanted.keys.every(
        (name) => _joined[name]?.state == ChannelState.subscribed,
      );

  void addHandler(ChatWebSocketEventHandler handler) => _handlers.add(handler);

  void removeHandler(ChatWebSocketEventHandler handler) =>
      _handlers.remove(handler);

  /// Called after the connection comes back: events may have been missed.
  void addResyncListener(VoidCallback listener) =>
      _resyncListeners.add(listener);

  void removeResyncListener(VoidCallback listener) =>
      _resyncListeners.remove(listener);

  /// Opens the connection (once) and joins the signed-in user's channel.
  /// Returns false when live updates are unavailable right now.
  Future<bool> connect({required int userId}) async {
    if (_userId != null && _userId != userId) await disconnect();
    _userId = userId;
    _wanted.putIfAbsent('private-user.$userId', () => _Wanted(_userEvents));

    if (_connected) {
      _joinWanted();
      return true;
    }

    return _connecting ??= _open().whenComplete(() => _connecting = null);
  }

  Future<bool> _open() async {
    try {
      final handshake = _handshake ??= Completer<void>();
      // Once started, the client retries by itself; just wait for it.
      if (!_started) {
        final client = _client ?? await _createClient();
        if (client == null) return false;
        _client = client;
        _started = true;
        await client.connect();
      }
      await handshake.future.timeout(connectTimeout);
      return true;
    } on TimeoutException {
      return false;
    } catch (e) {
      debugPrint('Reverb connect failed: $e');
      _started = false;
      return false;
    }
  }

  Future<ReverbClient?> _createClient() async {
    final config = await _loadConfig();
    if (config['enabled'] != true) {
      debugPrint('WebSocket disabled: Reverb not configured on server');
      return null;
    }

    final host = config['host']?.toString() ?? '';
    final port = (config['port'] as num?)?.toInt() ?? 443;
    final useTls = config['use_tls'] == true || config['scheme'] == 'https';
    final authEndpoint = config['auth_endpoint']?.toString() ?? '';
    final appKey = config['key']?.toString() ?? '';
    if (host.isEmpty || appKey.isEmpty || authEndpoint.isEmpty) return null;

    return ReverbClient.instance(
      host: host,
      port: port,
      appKey: appKey,
      useTLS: useTls,
      authEndpoint: authEndpoint,
      // Detects a connection that died silently (network switch, sleep).
      pingInterval: const Duration(seconds: 20),
      // Read per request: the token is refreshed while the app runs.
      authorizer: (channelName, socketId) async => {
        'Authorization': 'Bearer ${await _loadToken() ?? ''}',
        'Accept': 'application/json',
        'Content-Type': 'application/json',
      },
      onConnected: (_) => _onEstablished(),
      onDisconnected: () => _connected = false,
      onError: (error) => debugPrint('Reverb error: $error'),
    );
  }

  void _onEstablished() {
    if (_userId == null) {
      // A retry that was pending at sign-out reconnected: close it again.
      _quietly(() => _client?.disconnect());
      return;
    }
    _connected = true;
    // The client rejoins the channels it already has; this adds the others.
    _joinWanted();
    final handshake = _handshake;
    if (handshake != null && !handshake.isCompleted) handshake.complete();

    if (_wasConnected) {
      _resyncTimer?.cancel();
      _resyncTimer = Timer(resyncDelay, () {
        for (final listener in List.of(_resyncListeners)) {
          listener();
        }
      });
    }
    _wasConnected = true;
  }

  void _joinWanted() {
    for (final name in _wanted.keys.toList()) {
      _join(name);
    }
  }

  void _join(String name) {
    final client = _client;
    final wanted = _wanted[name];
    if (!_connected || client == null || wanted == null) return;
    if (_joined.containsKey(name)) return;

    try {
      final channel = client.subscribeToPrivateChannel(name);
      for (final event in wanted.events) {
        channel.bind(event, _dispatch);
      }
      _joined[name] = channel;
    } catch (e) {
      debugPrint('Reverb subscribe $name failed: $e');
    }
  }

  void _leave(String name) {
    if (_joined.remove(name) == null) return;
    _quietly(() => _client?.unsubscribeFromChannel(name));
  }

  /// The package writes "unsubscribe" frames without awaiting them, so on a
  /// closed socket they fail asynchronously. There is nothing to leave then.
  void _quietly(void Function() action) {
    runZonedGuarded(action, (e, _) => debugPrint('Reverb cleanup: $e'));
  }

  /// Keeps [channelName] joined until a matching [unsubscribe].
  Future<void> subscribe(String channelName, {List<String>? events}) async {
    final existing = _wanted[channelName];
    if (existing != null) {
      existing.holders++;
    } else {
      _wanted[channelName] = _Wanted(events ?? _eventsFor(channelName));
    }
    _join(channelName);
  }

  Future<void> unsubscribe(String channelName) async {
    final wanted = _wanted[channelName];
    if (wanted == null || --wanted.holders > 0) return;
    _wanted.remove(channelName);
    _leave(channelName);
  }

  /// Retries channels whose join was refused or lost; safe to call on resume.
  Future<void> refresh() async {
    for (final entry in _joined.entries.toList()) {
      if (entry.value.state != ChannelState.subscribed) _leave(entry.key);
    }
    _joinWanted();
  }

  static List<String> _eventsFor(String channelName) {
    if (channelName == 'private-drivers.nearby') {
      return const ['order.pool.changed'];
    }
    if (channelName.startsWith('private-conversation.')) {
      return const ['chat.message.sent', 'notification.sent'];
    }
    return const [
      'order.status.updated',
      'order.driver.assigned',
      'driver.location.updated',
      'notification.sent',
    ];
  }

  Future<void> subscribeUserChannel(int userId) async {
    _wanted.putIfAbsent('private-user.$userId', () => _Wanted(_userEvents));
    _join('private-user.$userId');
  }

  Future<void> subscribeOrder(int orderId) =>
      subscribe('private-order.$orderId');

  Future<void> unsubscribeOrder(int orderId) =>
      unsubscribe('private-order.$orderId');

  Future<void> subscribeConversation(int conversationId) =>
      subscribe('private-conversation.$conversationId');

  Future<void> unsubscribeConversation(int conversationId) =>
      unsubscribe('private-conversation.$conversationId');

  void _dispatch(String eventName, dynamic data) {
    var decoded = data;
    // The Pusher protocol sends event data as a JSON string.
    if (decoded is String) {
      try {
        decoded = jsonDecode(decoded);
      } on FormatException {
        return;
      }
    }
    if (decoded is! Map) return;
    final payload = Map<String, dynamic>.from(decoded);
    if (_isStale(eventName, payload)) return;

    for (final handler in List.of(_handlers)) {
      handler(eventName, payload);
    }
  }

  /// An order event reaches us on several channels, and may arrive late.
  bool _isStale(String eventName, Map<String, dynamic> payload) {
    final orderId = payload['order_id'];
    final version = (payload['status_version'] as num?)?.toInt();
    if (orderId == null || version == null) return false;

    final key = '$eventName:$orderId';
    final seen = _orderVersions[key];
    if (seen != null && version <= seen) return true;
    _orderVersions[key] = version;
    return false;
  }

  /// Signing out: forget every channel and close the connection.
  Future<void> disconnect() async {
    _userId = null;
    _connected = false;
    _wasConnected = false;
    _started = false;
    _handshake = null;
    _resyncTimer?.cancel();
    // Leave while the socket is still open, then close it.
    for (final name in _joined.keys.toList()) {
      _leave(name);
    }
    _wanted.clear();
    _orderVersions.clear();
    _quietly(() => _client?.disconnect());
  }
}
