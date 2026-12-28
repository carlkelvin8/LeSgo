import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/di/injection.dart';
import 'package:lezgo_rider/core/network/dio_client.dart';
import 'package:lezgo_rider/core/services/order_sync_controller.dart';
import 'package:lezgo_rider/core/services/rider_active_order_cache.dart';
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

Map<String, dynamic> _order(int id, String status, {bool mine = true}) => {
  'id': id,
  'status': status,
  'driver_id': mine ? 10 : null,
  'service_id': 1,
};

/// A rider's booking stays on screen, and theirs, until it is finished.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;
  late List<Map<String, dynamic>> serverOrders;
  late List<String> statusUpdates;
  late Response<dynamic> Function(RequestOptions request) onStatusUpdate;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    serverOrders = [];
    statusUpdates = [];
    onStatusUpdate = (request) => throw StateError('unexpected status update');
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.path.endsWith('/status')) {
              statusUpdates.add('${request.path} ${request.data}');
              final response = onStatusUpdate(request);
              if (response.statusCode == 200) return handler.resolve(response);
              return handler.reject(
                DioException.badResponse(
                  statusCode: response.statusCode!,
                  requestOptions: request,
                  response: response,
                ),
              );
            }
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: {
                  'success': true,
                  'data': switch (request.path) {
                    '/v1/orders' => serverOrders,
                    '/v1/orders/42' => {
                      ..._order(42, 'picked_up'),
                      'proof_images': ['proof_images/42/photo.jpg'],
                      'proof_image_urls': ['https://media.example.test/photo.jpg'],
                    },
                    '/v1/wallets/my/wallet' => {'balance': 1000},
                    _ => [
                      {'user_id': 7, 'is_available': true},
                    ],
                  },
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

  Future<RiderOrdersNotifier> onDutyWith(
    List<Map<String, dynamic>> held,
  ) async {
    serverOrders = held;
    final notifier = container.read(riderOrdersProvider.notifier);
    await until(() => container.read(riderDutyProvider));
    await notifier.loadOrders();
    return notifier;
  }

  test('a live update about a new booking leaves the current one', () async {
    await onDutyWith([_order(42, 'picked_up')]);
    serverOrders = [_order(43, 'pending', mine: false), _order(42, 'picked_up')];

    // The same event delivered three times.
    for (var i = 0; i < 3; i++) {
      container.read(riderOrderSyncProvider)(const OrderChange(orderIds: {43}));
    }
    await until(() => orders().availableOrders.isNotEmpty);

    expect(orders().activeOrder?.id, 42);
    expect(orders().activeOrder?.status, 'picked_up');
    expect(statusUpdates, isEmpty, reason: 'the app accepts nothing by itself');
  });

  test('accepting is refused on the phone while a booking is active', () async {
    final notifier = await onDutyWith([
      _order(43, 'pending', mine: false),
      _order(42, 'accepted'),
    ]);

    expect(await notifier.acceptOrder(43), isFalse);

    expect(statusUpdates, isEmpty);
    expect(orders().activeOrder?.id, 42);
    expect(orders().error, contains('active delivery'));
  });

  test('a booking assigned meanwhile appears when an accept is refused', () async {
    final notifier = await onDutyWith([_order(43, 'pending', mine: false)]);
    onStatusUpdate = (request) {
      // The server gave the rider order 44 a moment earlier.
      serverOrders = [_order(43, 'pending', mine: false), _order(44, 'accepted')];
      return Response(
        requestOptions: request,
        statusCode: 409,
        data: {
          'success': false,
          'message': 'Complete your active delivery before accepting another order.',
        },
      );
    };

    expect(await notifier.acceptOrder(43), isFalse);

    expect(orders().activeOrder?.id, 44);
    expect(orders().error, contains('active delivery'));
  });

  test('finishing a delivery keeps the booking assigned right after it', () async {
    final notifier = await onDutyWith([_order(42, 'picked_up')]);
    onStatusUpdate = (request) {
      serverOrders = [_order(43, 'accepted'), _order(42, 'completed')];
      return Response(
        requestOptions: request,
        statusCode: 200,
        data: {'success': true, 'data': _order(42, 'completed')},
      );
    };

    expect(await notifier.markCompleted(42), isTrue);

    expect(orders().activeOrder?.id, 43);
    expect((await RiderActiveOrderCache.loadOrder())?.id, 43);
  });

  test('finishing the only delivery leaves the rider free', () async {
    final notifier = await onDutyWith([_order(42, 'picked_up')]);
    onStatusUpdate = (request) {
      serverOrders = [_order(42, 'completed')];
      return Response(
        requestOptions: request,
        statusCode: 200,
        data: {'success': true, 'data': _order(42, 'completed')},
      );
    };

    expect(await notifier.markCompleted(42), isTrue);

    expect(orders().activeOrder, isNull);
    expect(await RiderActiveOrderCache.loadOrder(), isNull);
  });
}
