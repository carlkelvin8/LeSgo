import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../data/data_source/order_remote_datasource.dart';
import '../../../../data/data_source/dto/order/order_dto.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/services/chat_websocket_service.dart';
import '../../../../core/utils/fallback_gate.dart';
import '../../../../core/utils/api_error_mapper.dart';
import '../../../../core/utils/driver_display_utils.dart';

class DriverFindingState {
  final bool isSearching;
  final bool driverFound;
  final String? driverName;
  final String? driverId;
  final String? driverPhotoUrl;
  final String? driverPlateNumber;
  final String? driverPhone;
  final double? driverRating;
  final String? error;
  final String? orderId;

  /// Nobody accepted within the usual time. The order is still open and the
  /// search goes on; only the message changes.
  final bool takingLong;

  /// The order ended without a driver, so there is nothing left to retry.
  final bool closed;

  DriverFindingState({
    this.isSearching = false,
    this.driverFound = false,
    this.driverName,
    this.driverId,
    this.driverPhotoUrl,
    this.driverPlateNumber,
    this.driverPhone,
    this.driverRating,
    this.error,
    this.orderId,
    this.takingLong = false,
    this.closed = false,
  });

  DriverInfo? get driverInfo {
    if (!driverFound || driverName == null) return null;
    return DriverInfo(
      name: driverName!,
      phone: driverPhone,
      vehicleNumber: driverPlateNumber,
      photoUrl: driverPhotoUrl,
      rating: driverRating,
    );
  }

  DriverFindingState copyWith({
    bool? isSearching,
    bool? driverFound,
    String? driverName,
    String? driverId,
    String? driverPhotoUrl,
    String? driverPlateNumber,
    String? driverPhone,
    double? driverRating,
    String? error,
    String? orderId,
    bool? takingLong,
    bool clearError = false,
  }) {
    return DriverFindingState(
      isSearching: isSearching ?? this.isSearching,
      driverFound: driverFound ?? this.driverFound,
      driverName: driverName ?? this.driverName,
      driverId: driverId ?? this.driverId,
      driverPhotoUrl: driverPhotoUrl ?? this.driverPhotoUrl,
      driverPlateNumber: driverPlateNumber ?? this.driverPlateNumber,
      driverPhone: driverPhone ?? this.driverPhone,
      driverRating: driverRating ?? this.driverRating,
      error: clearError ? null : (error ?? this.error),
      orderId: orderId ?? this.orderId,
      takingLong: takingLong ?? this.takingLong,
      closed: closed,
    );
  }
}

/// Pure status rules for the driver search (unit-testable).
class DriverFindingRules {
  DriverFindingRules._();

  /// Statuses where no driver is working the order yet.
  static const _waiting = {
    '',
    'pending',
    'scheduled',
    'searching_driver',
    'searching',
    'finding_driver',
  };

  static const _dead = {'cancelled', 'canceled', 'failed', 'expired', 'rejected'};

  static bool isCancelled(String? status) =>
      _dead.contains((status ?? '').toLowerCase());

  /// A driver is considered found for any non-waiting, non-dead status
  /// (accepted, assigned, driver_arrived_at_pickup, in_progress, picked_up...)
  /// as long as the order carries a driver.
  static bool isDriverFound(String? status, int? driverId) {
    if (driverId == null) return false;
    final s = (status ?? '').toLowerCase();
    return !_waiting.contains(s) && !_dead.contains(s);
  }
}

class DriverFindingNotifier extends StateNotifier<DriverFindingState> {
  final OrderRemoteDataSource _orderDataSource;
  final Duration _pollInterval;
  final bool Function() _isLive;
  final _fallback = FallbackGate(whileLive: const Duration(seconds: 15));

  static bool _socketIsLive() =>
      getIt.isRegistered<ChatWebSocketService>() &&
      getIt<ChatWebSocketService>().isLive;

  /// Bumped on every start/cancel/reset; a poll loop only keeps writing state
  /// while its own token is still current.
  int _pollToken = 0;

  /// Completes with true when the poll interval passes, false when a live
  /// change asks for an early check.
  Completer<bool>? _wake;
  bool _checkRequested = false;

  DriverFindingNotifier({
    OrderRemoteDataSource? orderDataSource,
    Duration pollInterval = const Duration(seconds: 3),
    bool Function()? isLive,
  })  : _orderDataSource = orderDataSource ?? getIt<OrderRemoteDataSource>(),
        _pollInterval = pollInterval,
        _isLive = isLive ?? _socketIsLive,
        super(DriverFindingState());

  bool _isCurrent(int token) => mounted && token == _pollToken;

  @override
  void dispose() {
    _pollToken++;
    super.dispose();
  }

  /// A live change: look at the order now. Null means any order.
  void checkNow([Set<int>? orderIds]) {
    if (!mounted || !state.isSearching) return;
    if (orderIds != null &&
        !orderIds.contains(int.tryParse(state.orderId ?? ''))) {
      return;
    }
    final wake = _wake;
    if (wake != null && !wake.isCompleted) {
      wake.complete(false);
    } else {
      _checkRequested = true;
    }
  }

  Future<bool> _nextCheck() async {
    if (_checkRequested) {
      _checkRequested = false;
      return false;
    }
    final wake = _wake = Completer<bool>();
    final timer = Timer(_pollInterval, () {
      if (!wake.isCompleted) wake.complete(true);
    });
    final timedOut = await wake.future;
    timer.cancel();
    return timedOut;
  }

  Future<void> startFindingDriver(String orderId, String orderType) async {
    final token = ++_pollToken;
    _checkRequested = false;
    // Fresh state: nothing from a previous order may leak through.
    state = DriverFindingState(isSearching: true, orderId: orderId);

    try {
      final parsedId = int.parse(orderId);
      final orderResponse = await _orderDataSource.getOrder(parsedId);
      if (!_isCurrent(token)) return;
      final order = orderResponse.data;

      if (DriverFindingRules.isCancelled(order.status)) {
        _markCancelled();
        return;
      }

      if (DriverFindingRules.isDriverFound(order.status, order.driverId)) {
        _markDriverFound(orderId, order.driverId!, order);
        return;
      }

      await _pollForDriverAssignment(orderId, token);
    } catch (e) {
      if (!_isCurrent(token)) return;
      state = state.copyWith(
        isSearching: false,
        driverFound: false,
        error: ApiErrorMapper.message(
          e,
          fallbackEn: 'Could not load your order. Check your connection and try again.',
          fallbackTl: 'Hindi ma-load ang order. Subukan muli.',
        ),
      );
    }
  }

  Future<void> retry(String orderId, String orderType) {
    return startFindingDriver(orderId, orderType);
  }

  void _markCancelled() {
    state = DriverFindingState(
      orderId: state.orderId,
      error: 'Order was cancelled.',
      closed: true,
    );
  }

  void _markDriverFound(
    String orderId,
    int driverId,
    OrderDto order,
  ) {
    final driver = DriverInfo.fromOrder(order) ??
        DriverInfo(name: 'Driver #$driverId');

    // Build a new state rather than copyWith so no field of a previous
    // order's driver survives when this one has none.
    state = DriverFindingState(
      isSearching: false,
      driverFound: true,
      driverName: driver.name,
      driverId: driverId.toString(),
      driverPhotoUrl: driver.photoUrl,
      driverPlateNumber: driver.vehicleNumber,
      driverPhone: driver.phone,
      driverRating: driver.rating,
      orderId: orderId,
    );
  }

  Future<void> _pollForDriverAssignment(String orderId, int token) async {
    // About a minute at the default interval.
    const usualAttempts = 20;
    var attempts = 0;
    var pollErrors = 0;

    // The server keeps offering the order to riders until it is accepted or
    // cancelled, so the search ends only then or when the screen closes.
    while (true) {
      final timedOut = await _nextCheck();
      if (!_isCurrent(token)) return;
      // Early checks must not shorten how long the search lasts.
      if (timedOut) {
        attempts++;
        if (attempts == usualAttempts) {
          state = state.copyWith(takingLong: true);
        }
        // Go easy on the server once the wait is long.
        if (attempts > usualAttempts && attempts % 3 != 0) continue;
        if (!_fallback.due(live: _isLive())) continue;
      }

      try {
        final orderResponse =
            await _orderDataSource.getOrder(int.parse(orderId));
        if (!_isCurrent(token)) return;
        final order = orderResponse.data;

        if (DriverFindingRules.isCancelled(order.status)) {
          _markCancelled();
          return;
        }

        if (DriverFindingRules.isDriverFound(order.status, order.driverId)) {
          _markDriverFound(orderId, order.driverId!, order);
          return;
        }

        pollErrors = 0;
      } catch (e) {
        if (!_isCurrent(token)) return;
        pollErrors++;
        if (pollErrors >= 3) {
          state = state.copyWith(
            isSearching: false,
            driverFound: false,
            error: ApiErrorMapper.message(
              e,
              fallbackEn: 'Lost connection while finding a driver. Please retry.',
              fallbackTl: 'Nawala ang koneksyon habang naghahanap ng driver.',
            ),
          );
          return;
        }
      }
    }
  }

  Future<bool> cancelOrder(
    String orderId, {
    String reason = 'Cancelled by customer',
  }) async {
    // Stop any running poll loop first so it cannot rewrite state.
    _pollToken++;
    try {
      await _orderDataSource.cancelOrder(int.parse(orderId), reason);
      if (!mounted) return true;
      state = DriverFindingState();
      return true;
    } catch (e) {
      if (mounted) {
        state = state.copyWith(
          isSearching: false,
          error: ApiErrorMapper.message(
            e,
            fallbackEn: 'Failed to cancel order. Please try again.',
            fallbackTl: 'Hindi makansela ang order.',
          ),
        );
      }
      return false;
    }
  }

  /// The search screen closed. A newer search for another order keeps running.
  void stop(String orderId) {
    if (state.orderId == orderId) _pollToken++;
  }

  void reset() {
    _pollToken++;
    state = DriverFindingState();
  }
}

final driverFindingProvider =
    StateNotifierProvider<DriverFindingNotifier, DriverFindingState>(
  (ref) => DriverFindingNotifier(),
);
