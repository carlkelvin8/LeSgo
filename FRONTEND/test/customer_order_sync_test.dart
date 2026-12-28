import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/core/di/local_storage_service.dart';
import 'package:lesgo/core/network/dio_client.dart';
import 'package:lesgo/core/services/chat_websocket_service.dart';
import 'package:lesgo/core/services/order_polling_service.dart';
import 'package:lesgo/core/services/order_sync_controller.dart';
import 'package:lesgo/core/services/websocket_service.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo/data/data_source/realtime_remote_datasource.dart';
import 'package:lesgo/data/data_source/tracking_remote_datasource.dart';
import 'package:lesgo/presentation/provider/main/booking/driver_finding_provider.dart';
import 'package:lesgo/presentation/provider/main/orders/active_orders_provider.dart';
import 'package:lesgo/presentation/provider/main/orders/order_history_provider.dart';
import 'package:lesgo/presentation/provider/realtime/customer_order_sync.dart';
import 'package:pusher_reverb_flutter/pusher_reverb_flutter.dart';

import 'support/fake_reverb.dart';

class _Client implements DioClient {
  _Client(this.dio);
  @override
  final Dio dio;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Storage implements LocalStorageService {
  @override
  String? token = 'first';
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Socket implements ChatWebSocketService {
  final connectedAs = <int>[];
  @override
  bool get isConnected => true;
  @override
  Future<bool> connect({required int userId}) async {
    connectedAs.add(userId);
    return true;
  }

  @override
  Future<void> subscribeOrder(int orderId) async {}
  @override
  Future<void> unsubscribeOrder(int orderId) async {}
  @override
  void addHandler(ChatWebSocketEventHandler handler) {}
  @override
  void removeHandler(ChatWebSocketEventHandler handler) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, dynamic> _order(int id, String status, {int? driver}) => {
  'id': id,
  'customer_id': 1,
  'driver_id': driver,
  'service_id': 1,
  'pickup_address': 'Somewhere',
  'pickup_lat': 18.6,
  'pickup_lng': 121.0,
  'pickup_contact_name': 'a',
  'pickup_contact_phone': '09170000000',
  'dropoff_address': 'Elsewhere',
  'dropoff_lat': 18.61,
  'dropoff_lng': 121.01,
  'dropoff_contact_name': 'b',
  'dropoff_contact_phone': '09170000001',
  'discount_amount': 0,
  'status': status,
  'estimated_distance_m': 1000,
  'estimated_fare': 50,
  'payment_method': 'cash',
  'payment_status': 'pending',
};

void main() {
  late List<Map<String, dynamic>> pageOne;
  late Map<String, dynamic> single;
  late int listRequests;
  late int singleRequests;
  late int myId;
  late _Client client;

  setUp(() {
    pageOne = [_order(5, 'pending')];
    single = _order(5, 'pending');
    listRequests = 0;
    singleRequests = 0;
    myId = 7;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final Object body;
            if (request.path.endsWith('/orders')) {
              listRequests++;
              body = {
                'success': true,
                'data': pageOne,
                'meta': {
                  'current_page': request.queryParameters['page'],
                  'last_page': 2,
                },
              };
            } else if (RegExp(r'/orders/\d+$').hasMatch(request.path)) {
              singleRequests++;
              body = {'success': true, 'data': single};
            } else if (request.path.endsWith('/me')) {
              body = {
                'success': true,
                'user': {'id': myId},
              };
            } else {
              body = {'success': false};
            }
            handler.resolve(Response(requestOptions: request, data: body));
          },
        ),
      );
    client = _Client(dio);
    getIt.registerSingleton<DioClient>(client);
    getIt.registerSingleton<OrderRemoteDataSource>(
      OrderRemoteDataSource(client),
    );
  });

  tearDown(() async => getIt.reset());

  test('order events for the signed-in customer become one refresh', () async {
    final server = FakeReverb();
    await server.start();
    // ignore: invalid_use_of_visible_for_testing_member
    ReverbClient.resetInstance();
    final changes = <OrderChange>[];
    final sync = OrderSyncController(
      socket: ChatWebSocketService.withSources(
        loadConfig: () async => server.config,
        loadToken: () async => 'token',
        resyncDelay: const Duration(milliseconds: 100),
      ),
      onChange: changes.add,
      debounce: const Duration(milliseconds: 60),
    );
    addTearDown(() async {
      await sync.stop();
      await server.stop();
    });

    await sync.start(7);
    await sync.start(7);
    await until(() => server.subscribed.isNotEmpty);
    expect(server.subscribed, ['private-user.7']);

    server.push('private-user.7', 'order.status.updated', {
      'order_id': 5,
      'new_status': 'completed',
      'status_version': 1,
    });
    server.push('private-user.7', 'order.driver.assigned', {'order_id': 6});
    await until(() => changes.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(changes, hasLength(1));
    expect(changes.single.orderIds, {5, 6});
    expect(changes.single.finished, isTrue);

    changes.clear();
    await server.drop();
    await until(() => changes.any((c) => c.everything));
  });

  test('a watched order is refetched as soon as it changes', () async {
    final polling = OrderPollingService(getIt<OrderRemoteDataSource>());
    final statuses = <String>[];
    final cancel = polling.watchOrder(
      5,
      listener: (u) => statuses.add(u.status),
    );
    addTearDown(cancel);
    await until(() => statuses.length == 1);

    single = _order(5, 'accepted', driver: 3);
    polling.refresh({99});
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(statuses, ['pending']);

    polling.refresh({5});
    await until(() => statuses.length == 2);
    expect(statuses.last, 'accepted');
  });

  test(
    'driver search notices the assignment without waiting to poll',
    () async {
      final finding = DriverFindingNotifier(
        pollInterval: const Duration(hours: 1),
      );
      addTearDown(finding.dispose);
      unawaitedSearch(finding.startFindingDriver('5', 'lesgo'));
      await until(() => singleRequests == 1);

      single = _order(5, 'accepted', driver: 3);
      finding.checkNow({5});

      await until(() => finding.debugState.driverFound);
    },
  );

  test('while updates are live the driver search barely polls', () async {
    final finding = DriverFindingNotifier(
      pollInterval: const Duration(milliseconds: 20),
      isLive: () => true,
    );
    addTearDown(finding.dispose);

    unawaitedSearch(finding.startFindingDriver('5', 'lesgo'));
    await until(() => finding.debugState.takingLong);

    expect(singleRequests, lessThanOrEqualTo(3));
  });

  test('the search stays open as long as the order does', () async {
    final finding = DriverFindingNotifier(
      pollInterval: const Duration(milliseconds: 5),
      isLive: () => false,
    );
    addTearDown(finding.dispose);
    unawaitedSearch(finding.startFindingDriver('5', 'lesgo'));
    await until(() => finding.debugState.takingLong);

    // The paid order still waits for riders, so this is not a failure.
    expect(finding.debugState.isSearching, isTrue);
    expect(finding.debugState.error, isNull);

    single = _order(5, 'accepted', driver: 3);
    await until(() => finding.debugState.driverFound);
    expect(finding.debugState.takingLong, isFalse);
  });

  test('leaving the screen ends the search', () async {
    final finding = DriverFindingNotifier(
      pollInterval: const Duration(milliseconds: 5),
      isLive: () => false,
    );
    addTearDown(finding.dispose);
    unawaitedSearch(finding.startFindingDriver('5', 'lesgo'));
    await until(() => singleRequests > 1);

    finding.stop('5');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final asked = singleRequests;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(singleRequests, asked);
  });

  test('history updates in place and keeps pages already loaded', () async {
    final history = OrderHistoryNotifier();
    addTearDown(history.dispose);
    await until(() => history.debugState.orders.length == 1);
    // A second page the user had scrolled to.
    pageOne = [_order(4, 'completed')];
    await history.loadOrders();
    pageOne = [_order(6, 'pending'), _order(5, 'accepted', driver: 3)];

    await history.sync(const OrderChange(orderIds: {5, 6}));

    final orders = history.debugState.orders;
    expect(orders.map((o) => o.id).take(2), [6, 5]);
    expect(orders[1].status, 'accepted');
    expect(history.debugState.isLoading, isFalse);
  });

  test('a change updates loaded lists and is announced to screens', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final heard = <OrderChange>[];
    container.listen(orderChangeProvider, (_, next) {
      if (next != null) heard.add(next.change);
    });
    await container.read(activeOrdersProvider.notifier).loadActiveOrders();
    pageOne = [_order(5, 'accepted', driver: 3)];
    listRequests = 0;

    const change = OrderChange(orderIds: {5});
    container.read(customerOrderSyncProvider)(change);
    await until(
      () =>
          container.read(activeOrdersProvider).orders.single.status ==
          'accepted',
    );
    container.read(customerOrderSyncProvider)(change);
    await until(() => listRequests == 2);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(heard, hasLength(2));
    expect(listRequests, 2, reason: 'screens that were never opened stay idle');
  });

  test('live tracking follows whoever is signed in now', () async {
    final storage = _Storage();
    final socket = _Socket();
    getIt.registerSingleton<LocalStorageService>(storage);
    getIt.registerSingleton<ChatWebSocketService>(socket);
    getIt.registerSingleton<RealtimeRemoteDataSource>(
      RealtimeRemoteDataSource(client),
    );
    getIt.registerSingleton<TrackingRemoteDataSource>(
      TrackingRemoteDataSource(client),
    );
    final tracking = WebSocketService();

    await tracking.subscribeToOrder(5, 'first');
    await tracking.unsubscribeFromOrder(5);
    myId = 8;
    storage.token = 'second';
    await tracking.subscribeToOrder(5, 'second');
    await tracking.unsubscribeFromOrder(5);

    expect(socket.connectedAs, [7, 8]);
  });
}

void unawaitedSearch(Future<void> search) {
  search.ignore();
}
