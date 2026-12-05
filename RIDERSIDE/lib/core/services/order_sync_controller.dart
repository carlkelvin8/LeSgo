import 'dart:async';

import 'package:flutter/foundation.dart';

import 'chat_websocket_service.dart';

/// Who is signed in, as far as live order updates are concerned.
@immutable
class RealtimeAccount {
  const RealtimeAccount({
    required this.userId,
    this.partnerId,
    this.isDriver = false,
  });

  final int userId;
  final int? partnerId;
  final bool isDriver;

  /// Channels besides the user's own, which the socket always joins.
  List<String> get channels => [
    if (partnerId != null) 'private-orders.partner.$partnerId',
    if (isDriver) 'private-driver.$userId',
    if (isDriver) 'private-drivers.nearby',
  ];

  @override
  bool operator ==(Object other) =>
      other is RealtimeAccount &&
      other.userId == userId &&
      other.partnerId == partnerId &&
      other.isDriver == isDriver;

  @override
  int get hashCode => Object.hash(userId, partnerId, isDriver);
}

/// What the screens have to fetch again.
@immutable
class OrderChange {
  const OrderChange({
    this.orderIds = const {},
    this.everything = false,
    this.finished = false,
  });

  final Set<int> orderIds;

  /// Events may have been missed: refetch regardless of ids.
  final bool everything;

  /// An order was completed or cancelled, so money and history moved too.
  final bool finished;

  bool concerns(int orderId) => everything || orderIds.contains(orderId);
}

/// Turns socket events into "fetch these again". The API stays the source of
/// truth: events only say when to ask.
class OrderSyncController {
  OrderSyncController({
    required this.socket,
    required this.onChange,
    this.debounce = const Duration(milliseconds: 150),
    this.firstRetry = const Duration(seconds: 5),
    this.maxRetry = const Duration(seconds: 60),
  });

  static const _orderEvents = {
    'order.status.updated',
    'order.driver.assigned',
    'order.pool.changed',
  };

  final ChatWebSocketService socket;
  final void Function(OrderChange change) onChange;

  /// Events arriving together cause one fetch.
  final Duration debounce;
  final Duration firstRetry;
  final Duration maxRetry;

  RealtimeAccount? _account;
  Timer? _flushTimer;
  Timer? _retryTimer;
  Duration? _retryDelay;
  final Set<int> _pending = {};
  bool _pendingFinished = false;

  Future<void> start(RealtimeAccount account) async {
    if (_account == account) return;
    await stop();
    _account = account;
    socket.addHandler(_onEvent);
    socket.addResyncListener(_onResync);
    for (final channel in account.channels) {
      await socket.subscribe(channel);
    }
    await _connect(account);
  }

  Future<void> stop() async {
    if (_account == null) return;
    _account = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _retryTimer?.cancel();
    _retryDelay = null;
    _pending.clear();
    _pendingFinished = false;
    socket.removeHandler(_onEvent);
    socket.removeResyncListener(_onResync);
    await socket.disconnect();
  }

  /// Back in the foreground: repair the connection and catch up.
  Future<void> resume() async {
    final account = _account;
    if (account == null) return;
    onChange(const OrderChange(everything: true));
    await socket.refresh();
    await _connect(account);
  }

  Future<void> _connect(RealtimeAccount account) async {
    _retryTimer?.cancel();
    final connected = await socket.connect(userId: account.userId);
    if (_account != account) return;

    if (connected) {
      // A connection that needed retries has a gap behind it.
      if (_retryDelay != null) onChange(const OrderChange(everything: true));
      _retryDelay = null;
      return;
    }

    final delay = _retryDelay == null ? firstRetry : _retryDelay! * 2;
    _retryDelay = delay > maxRetry ? maxRetry : delay;
    _retryTimer = Timer(_retryDelay!, () => unawaited(_connect(account)));
  }

  void _onEvent(String eventName, Map<String, dynamic> payload) {
    if (!_orderEvents.contains(eventName)) return;
    final orderId = (payload['order_id'] as num?)?.toInt();
    if (orderId == null) return;
    _pending.add(orderId);
    final status = payload['new_status'] ?? payload['status'];
    if (status == 'completed' || status == 'cancelled') _pendingFinished = true;
    _flushTimer ??= Timer(debounce, _flush);
  }

  void _flush() {
    _flushTimer = null;
    final change = OrderChange(
      orderIds: Set<int>.of(_pending),
      finished: _pendingFinished,
    );
    _pending.clear();
    _pendingFinished = false;
    if (change.orderIds.isNotEmpty) onChange(change);
  }

  void _onResync() => onChange(const OrderChange(everything: true));
}
