import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/injection.dart';
import '../../../core/services/order_polling_service.dart';
import '../../../core/services/order_sync_controller.dart';
import '../../../core/services/websocket_service.dart';
import '../main/booking/driver_finding_provider.dart';
import '../main/lespay/lespay_provider.dart';
import '../main/orders/active_orders_provider.dart';
import '../main/orders/order_history_provider.dart';
import '../main/transactions/transactions_provider.dart';

/// The latest live change, for screens that hold their own copy of an order.
/// Numbered so that two identical changes are both heard.
final orderChangeProvider = StateProvider<({int number, OrderChange change})?>(
  (ref) => null,
);

/// Brings the customer's data up to date after a change. Only what a screen has
/// already loaded is refetched; the rest loads when opened.
final customerOrderSyncProvider = Provider<void Function(OrderChange change)>((
  ref,
) {
  var number = 0;
  return (change) {
    final ids = change.everything ? null : change.orderIds;
    ref.read(orderChangeProvider.notifier).state = (
      number: ++number,
      change: change,
    );

    if (ref.exists(activeOrdersProvider)) {
      unawaited(ref.read(activeOrdersProvider.notifier).sync());
    }
    if (ref.exists(orderHistoryProvider)) {
      unawaited(ref.read(orderHistoryProvider.notifier).sync(change));
    }
    if (ref.exists(driverFindingProvider)) {
      ref.read(driverFindingProvider.notifier).checkNow(ids);
    }
    if (getIt.isRegistered<OrderPollingService>()) {
      getIt<OrderPollingService>().refresh(ids);
    }
    // Live tracking hears each event itself; only a gap needs a refetch.
    if (change.everything && getIt.isRegistered<WebSocketService>()) {
      unawaited(getIt<WebSocketService>().refresh());
    }

    if (!change.finished && !change.everything) return;
    if (ref.exists(transactionsProvider)) {
      unawaited(ref.read(transactionsProvider.notifier).refreshTransactions());
    }
    if (ref.exists(lespayProvider)) {
      unawaited(ref.read(lespayProvider.notifier).loadWallet());
    }
  };
});
