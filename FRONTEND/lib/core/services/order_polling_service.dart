import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:injectable/injectable.dart';

import '../constants/polling_intervals.dart';
import '../di/injection.dart';
import '../utils/fallback_gate.dart';
import '../utils/order_status_utils.dart';
import '../../data/data_source/dto/order/order_dto.dart';
import '../../data/data_source/order_remote_datasource.dart';
import 'chat_websocket_service.dart';

enum OrderPollTier {
  waiting,
  status,
}

class OrderPollUpdate {
  final int orderId;
  final String status;
  final OrderDto order;

  const OrderPollUpdate({
    required this.orderId,
    required this.status,
    required this.order,
  });
}

typedef OrderPollListener = void Function(OrderPollUpdate update);

/// Single shared poller per order — avoids duplicate 5s timers across screens.
@lazySingleton
class OrderPollingService {
  final OrderRemoteDataSource _orderRemoteDataSource;
  final Map<int, _OrderPollEntry> _entries = {};

  final bool Function() _isLive;

  OrderPollingService(
    this._orderRemoteDataSource, {
    @ignoreParam bool Function()? isLive,
  }) : _isLive = isLive ?? _socketIsLive;

  static bool _socketIsLive() =>
      getIt.isRegistered<ChatWebSocketService>() &&
      getIt<ChatWebSocketService>().isLive;

  /// Returns a cancel function. Call it in [State.dispose].
  VoidCallback watchOrder(
    int orderId, {
    OrderPollTier tier = OrderPollTier.status,
    required OrderPollListener listener,
  }) {
    final entry = _entries.putIfAbsent(
      orderId,
      () => _OrderPollEntry(orderId, _orderRemoteDataSource, _isLive),
    );

    entry.refCount++;
    entry.applyTier(tier);
    entry.listeners.add(listener);
    entry.ensureRunning();

    return () => _release(orderId, listener);
  }

  /// A live change: fetch now instead of at the next tick. Null means every
  /// watched order.
  void refresh([Set<int>? orderIds]) {
    for (final entry in _entries.values.toList()) {
      if (orderIds == null || orderIds.contains(entry.orderId)) {
        entry.pollNow();
      }
    }
  }

  void _release(int orderId, OrderPollListener listener) {
    final entry = _entries[orderId];
    if (entry == null) return;

    entry.listeners.remove(listener);
    entry.refCount = (entry.refCount - 1).clamp(0, 999);
    if (entry.refCount <= 0 && entry.listeners.isEmpty) {
      entry.dispose();
      _entries.remove(orderId);
    }
  }
}

class _OrderPollEntry {
  _OrderPollEntry(this.orderId, this._orderRemoteDataSource, this._isLive);

  final bool Function() _isLive;
  final _fallback = FallbackGate();

  void _tick() {
    if (_fallback.due(live: _isLive())) unawaited(_poll());
  }

  final int orderId;
  final OrderRemoteDataSource _orderRemoteDataSource;
  final Set<OrderPollListener> listeners = {};
  Timer? _timer;
  OrderPollTier _tier = OrderPollTier.status;
  int refCount = 0;
  bool _inFlight = false;
  bool _again = false;

  void applyTier(OrderPollTier tier) {
    if (tier == OrderPollTier.waiting && _tier != OrderPollTier.waiting) {
      _tier = OrderPollTier.waiting;
      _restartTimer();
    }
  }

  Duration get _interval => _tier == OrderPollTier.waiting
      ? PollingIntervals.waiting
      : PollingIntervals.orderStatus;

  void ensureRunning() {
    _timer ??= Timer.periodic(_interval, (_) => _tick());
    unawaited(_poll());
  }

  void pollNow() {
    // The request in flight may predate the change; follow it with another.
    if (_inFlight) {
      _again = true;
    } else {
      unawaited(_poll());
    }
  }

  void _restartTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(_interval, (_) => _tick());
  }

  Future<void> _poll() async {
    if (_inFlight || listeners.isEmpty) return;
    _inFlight = true;

    try {
      final response = await _orderRemoteDataSource.getOrder(orderId);
      if (!response.success) return;

      final order = response.data;
      final update = OrderPollUpdate(
        orderId: orderId,
        status: order.status,
        order: order,
      );

      for (final listener in List<OrderPollListener>.from(listeners)) {
        listener(update);
      }

      if (OrderStatusUtils.isTerminal(order.status)) {
        _timer?.cancel();
        _timer = null;
      }
    } catch (e) {
      debugPrint('OrderPollingService poll failed for $orderId: $e');
    } finally {
      _inFlight = false;
      if (_again) {
        _again = false;
        unawaited(_poll());
      }
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    listeners.clear();
  }
}
