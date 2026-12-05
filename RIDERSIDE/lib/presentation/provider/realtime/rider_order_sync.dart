import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/order_sync_controller.dart';
import '../main/riderside/rider_history_provider.dart';
import '../main/riderside/rider_orders_provider.dart';
import '../main/riderside/rider_wallet_provider.dart';

/// The latest live change, for screens that hold their own copy of an order.
/// Numbered so that two identical changes are both heard.
final riderOrderChangeProvider =
    StateProvider<({int number, OrderChange change})?>((ref) => null);

/// Brings the rider's data up to date after a change.
final riderOrderSyncProvider = Provider<void Function(OrderChange change)>((
  ref,
) {
  var number = 0;
  return (change) {
    unawaited(ref.read(riderOrdersProvider.notifier).syncOrders());
    ref.read(riderOrderChangeProvider.notifier).state = (
      number: ++number,
      change: change,
    );
    if (!change.finished && !change.everything) return;
    // Only what a screen has already loaded; the rest loads when opened.
    if (ref.exists(riderHistoryProvider)) {
      unawaited(
        ref.read(riderHistoryProvider.notifier).loadHistory(silent: true),
      );
    }
    if (ref.exists(riderWalletProvider)) {
      unawaited(ref.read(riderWalletProvider.notifier).loadWallet(silent: true));
    }
  };
});
