import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/di/injection.dart';
import 'package:lezgo_rider/core/network/dio_client.dart';
import 'package:lezgo_rider/core/services/order_sync_controller.dart';
import 'package:lezgo_rider/presentation/provider/auth/rider_auth_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/riderside/rider_duty_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/riderside/rider_location_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/riderside/rider_orders_provider.dart';
import 'package:lezgo_rider/presentation/provider/realtime/rider_order_sync.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_reverb.dart' show until;

class _Client implements DioClient {
  _Client(this.dio);
  @override
  final Dio dio;
  @override
  void initialize() {}
}

class _Auth extends RiderAuthNotifier {
  _Auth() {
    state = RiderAuthState(
      isLoggedIn: true,
      user: RiderUser(
        id: 7,
        name: 'Rider',
        email: 'rider@example.test',
        role: 'driver',
        driverProfileId: 10,
      ),
    );
  }
}

class _Location extends StateNotifier<RiderLocationState>
    implements RiderLocationNotifier {
  _Location() : super(const RiderLocationState());
  @override
  Future<void> startTracking({int? orderId}) async {}
  @override
  Future<void> stopTracking() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late List<Map<String, dynamic>> serverOrders;
  late bool serverOnDuty;
  late int orderRequests;

  Map<String, dynamic> order(String status) => {
    'id': 42,
    'status': status,
    'driver_id': 10,
    'service_id': 1,
  };

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    serverOrders = [order('accepted')];
    serverOnDuty = true;
    orderRequests = 0;
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            final isOrders = request.path == '/v1/orders';
            if (isOrders) orderRequests++;
            handler.resolve(
              Response(
                requestOptions: request,
                data: {
                  'success': true,
                  'data': isOrders
                      ? serverOrders
                      : [
                          {'user_id': 7, 'is_available': serverOnDuty},
                        ],
                },
              ),
            );
          },
        ),
      );
    getIt.registerSingleton<DioClient>(_Client(dio));
    container = ProviderContainer(
      overrides: [
        riderAuthProvider.overrideWith((ref) => _Auth()),
        riderLocationProvider.overrideWith((ref) => _Location()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await getIt.reset();
  });

  RiderOrdersState orders() => container.read(riderOrdersProvider);

  /// The signed-in rider holds order 42, on or off duty.
  Future<void> holdOrder({required bool onDuty}) async {
    serverOnDuty = onDuty;
    final notifier = container.read(riderOrdersProvider.notifier);
    if (onDuty) {
      await until(() => container.read(riderDutyProvider));
    }
    await notifier.loadOrders();
    expect(orders().activeOrder?.id, 42);
  }

  test('a cancellation clears the delivery without waiting for a poll', () async {
    await holdOrder(onDuty: true);
    serverOrders = [order('cancelled')];

    container.read(riderOrderSyncProvider)(const OrderChange(orderIds: {42}));

    await until(() => orders().activeOrder == null);
  });

  test('a delivery held while off duty is still kept current', () async {
    await holdOrder(onDuty: false);
    serverOrders = [order('cancelled')];

    container.read(riderOrderSyncProvider)(const OrderChange(orderIds: {42}));

    await until(() => orders().activeOrder == null);
  });

  test('off duty with nothing in hand, a change fetches nothing', () async {
    serverOnDuty = false;
    container.read(riderOrdersProvider.notifier);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    orderRequests = 0;

    container.read(riderOrderSyncProvider)(const OrderChange(orderIds: {99}));
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(orderRequests, 0);
  });

  test('screens holding their own copy hear every change', () async {
    final heard = <OrderChange>[];
    container.listen(riderOrderChangeProvider, (_, next) {
      if (next != null) heard.add(next.change);
    });

    const same = OrderChange(everything: true);
    container.read(riderOrderSyncProvider)(same);
    await Future<void>.delayed(Duration.zero);
    container.read(riderOrderSyncProvider)(same);
    await Future<void>.delayed(Duration.zero);

    expect(heard, hasLength(2));
  });

  test('a change concerns an order it names, or all after a gap', () {
    expect(const OrderChange(orderIds: {42}).concerns(42), isTrue);
    expect(const OrderChange(orderIds: {42}).concerns(7), isFalse);
    expect(const OrderChange(everything: true).concerns(7), isTrue);
  });
}
