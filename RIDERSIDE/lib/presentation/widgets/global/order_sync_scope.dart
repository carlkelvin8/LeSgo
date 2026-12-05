import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/chat_websocket_service.dart';
import '../../../core/services/order_sync_controller.dart';
import '../../provider/auth/rider_auth_provider.dart';
import '../../provider/main/merchantside/merchant_wallet_provider.dart';
import '../../provider/realtime/merchant_order_sync.dart';
import '../../provider/realtime/rider_order_sync.dart';

/// Keeps live order updates running for whoever is signed in, on every screen.
class OrderSyncScope extends ConsumerStatefulWidget {
  const OrderSyncScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OrderSyncScope> createState() => _OrderSyncScopeState();
}

class _OrderSyncScopeState extends ConsumerState<OrderSyncScope>
    with WidgetsBindingObserver {
  late final OrderSyncController _sync = OrderSyncController(
    socket: ChatWebSocketService.instance,
    onChange: _apply,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual<RealtimeAccount?>(
      riderAuthProvider.select((s) => _accountFor(s.user)),
      (_, account) => unawaited(
        account == null ? _sync.stop() : _sync.start(account),
      ),
      fireImmediately: true,
    );
  }

  static RealtimeAccount? _accountFor(RiderUser? user) {
    if (user == null) return null;
    final worksForStore = user.isMerchant || user.isStaff;
    return RealtimeAccount(
      userId: user.id,
      partnerId: worksForStore ? user.partnerId : null,
      isDriver: user.isDriver,
    );
  }

  void _apply(OrderChange change) {
    if (!mounted) return;
    final user = ref.read(riderAuthProvider).user;
    if (user == null) return;

    if (user.isDriver) ref.read(riderOrderSyncProvider)(change);

    if (user.isMerchant || user.isStaff) {
      refreshMerchantOrders(ref.invalidate, change);
      if ((change.finished || change.everything) &&
          ref.exists(merchantWalletProvider)) {
        unawaited(
          ref.read(merchantWalletProvider.notifier).loadWallet(silent: true),
        );
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_sync.resume());
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _sync.pause();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_sync.stop());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
