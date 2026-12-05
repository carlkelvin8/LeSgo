import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/services/chat_websocket_service.dart';
import 'package:lezgo_rider/core/services/order_sync_controller.dart';
import 'package:lezgo_rider/data/data_source/dto/merchant/order_dto.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_orders_provider.dart';
import 'package:lezgo_rider/presentation/provider/realtime/merchant_order_sync.dart';
import 'package:pusher_reverb_flutter/pusher_reverb_flutter.dart';

import 'support/fake_reverb.dart';

const _merchant = RealtimeAccount(userId: 7, partnerId: 3);

void main() {
  late FakeReverb server;
  late ChatWebSocketService socket;
  late OrderSyncController sync;
  late List<OrderChange> changes;
  late bool serverEnabled;

  setUp(() async {
    server = FakeReverb();
    await server.start();
    serverEnabled = true;
    changes = [];
    // ignore: invalid_use_of_visible_for_testing_member
    ReverbClient.resetInstance();
    socket = ChatWebSocketService.withSources(
      loadConfig: () async =>
          serverEnabled ? server.config : {'enabled': false},
      loadToken: () async => 'token',
      resyncDelay: const Duration(milliseconds: 100),
    );
    sync = OrderSyncController(
      socket: socket,
      onChange: changes.add,
      debounce: const Duration(milliseconds: 60),
      firstRetry: const Duration(milliseconds: 100),
    );
  });

  tearDown(() async {
    await sync.stop();
    await server.stop();
  });

  Map<String, dynamic> update(int id, String status, int version) => {
    'order_id': id,
    'new_status': status,
    'status_version': version,
  };

  test('a store joins its own order channel, a rider theirs and the pool', () async {
    expect(_merchant.channels, ['private-orders.partner.3']);
    expect(const RealtimeAccount(userId: 9, isDriver: true).channels, [
      'private-driver.9',
      'private-drivers.nearby',
    ]);

    await sync.start(_merchant);
    await until(() => server.subscribed.length == 2);
    expect(server.subscribed.toSet(), {
      'private-user.7',
      'private-orders.partner.3',
    });
  });

  test('a burst of order events becomes one refresh naming the orders', () async {
    await sync.start(_merchant);
    await until(() => server.subscribed.length == 2);

    server.push('private-orders.partner.3', 'order.status.updated', update(5, 'accepted', 1));
    server.push('private-orders.partner.3', 'order.status.updated', update(6, 'pending', 1));
    server.push('private-user.7', 'order.driver.assigned', {'order_id': 5});

    await until(() => changes.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(changes, hasLength(1));
    expect(changes.single.orderIds, {5, 6});
    expect(changes.single.everything, isFalse);
  });

  test('chat traffic does not refresh orders', () async {
    await sync.start(_merchant);
    await until(() => server.subscribed.length == 2);

    server.push('private-user.7', 'chat.message.sent', {'id': 1});
    await Future<void>.delayed(const Duration(milliseconds: 150));

    expect(changes, isEmpty);
  });

  test('a reconnect and a return to the foreground refresh everything', () async {
    await sync.start(_merchant);
    await until(() => server.subscribed.length == 2);

    await server.drop();
    await until(() => changes.any((c) => c.everything));

    changes.clear();
    sync.pause();
    await sync.resume();
    await until(() => changes.any((c) => c.everything));
  });

  test('if live updates are unavailable at sign-in it keeps trying', () async {
    serverEnabled = false;
    await sync.start(_merchant);
    expect(server.connections, 0);

    serverEnabled = true;

    await until(() => server.subscribed.length == 2);
    await until(() => changes.any((c) => c.everything));
  });

  test('starting twice adds no second listener; stopping removes it', () async {
    await sync.start(_merchant);
    await sync.start(_merchant);
    await until(() => server.subscribed.length == 2);

    server.push('private-user.7', 'order.status.updated', update(5, 'accepted', 1));
    await until(() => changes.isNotEmpty);
    expect(changes, hasLength(1));

    await sync.stop();
    changes.clear();
    await sync.resume();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(changes, isEmpty);
  });

  test('a change refetches the store order list and the open order', () async {
    var lists = 0;
    var details = 0;
    final order = OrderDto.fromJson({
      'id': 5,
      'customer_id': 1,
      'service_id': 1,
      'status': 'pending',
    });
    final container = ProviderContainer(
      overrides: [
        merchantOrdersProvider.overrideWith((ref) async {
          lists++;
          return [order];
        }),
        merchantOrderDetailProvider.overrideWith((ref, id) async {
          details++;
          return order;
        }),
      ],
    );
    addTearDown(container.dispose);
    container.listen(merchantOrdersProvider, (_, _) {});
    container.listen(merchantOrderDetailProvider(5), (_, _) {});
    await container.read(merchantOrdersProvider.future);
    await container.read(merchantOrderDetailProvider(5).future);

    refreshMerchantOrders(container.invalidate, const OrderChange(orderIds: {5}));
    await container.read(merchantOrdersProvider.future);
    await container.read(merchantOrderDetailProvider(5).future);

    expect(lists, 2);
    expect(details, 2);
  });
}
