import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/di/injection.dart';
import '../../../core/services/chat_websocket_service.dart';
import '../../../core/services/order_sync_controller.dart';
import '../../provider/auth/auth_provider.dart';
import '../../provider/realtime/customer_order_sync.dart';

/// Keeps live order updates running for the signed-in customer, on every screen.
class OrderSyncScope extends ConsumerStatefulWidget {
  const OrderSyncScope({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<OrderSyncScope> createState() => _OrderSyncScopeState();
}

class _OrderSyncScopeState extends ConsumerState<OrderSyncScope>
    with WidgetsBindingObserver {
  late final OrderSyncController _sync = OrderSyncController(
    socket: getIt<ChatWebSocketService>(),
    onChange: (change) {
      if (mounted) ref.read(customerOrderSyncProvider)(change);
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual<int?>(
      authProvider.select((s) => int.tryParse(s.user?.id ?? '')),
      (_, userId) =>
          unawaited(userId == null ? _sync.stop() : _sync.start(userId)),
      fireImmediately: true,
    );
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
