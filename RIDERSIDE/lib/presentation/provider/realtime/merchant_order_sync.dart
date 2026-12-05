import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/order_sync_controller.dart';
import '../main/merchantside/merchant_orders_provider.dart';

/// Refetches the store's orders after a change. Dashboard counts, analytics,
/// preparation timers, history and the new-order alarm all derive from the
/// order list, so they follow.
void refreshMerchantOrders(
  void Function(ProviderOrFamily provider) invalidate,
  OrderChange change,
) {
  invalidate(merchantOrdersProvider);
  if (change.everything) {
    invalidate(merchantOrderDetailProvider);
    return;
  }
  for (final id in change.orderIds) {
    invalidate(merchantOrderDetailProvider(id));
  }
}
