import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/network/dio_client.dart';
import 'package:lesgo/data/data_source/dto/order/create_order_request_dto.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo_shared/lesgo_shared.dart';

class _FakeDioClient implements DioClient {
  _FakeDioClient(this.dio);

  @override
  final Dio dio;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

CreateOrderRequestDto _request({int distance = 3000}) => CreateOrderRequestDto(
  serviceId: 1,
  estimatedDistanceM: distance,
  pickup: OrderAddressDto(address: 'Store', lat: 18.6, lng: 121.0),
  dropoff: OrderAddressDto(address: 'Home', lat: 18.61, lng: 121.01),
);

/// Answers each request with the next step: a status code, or a Dio failure.
(OrderRemoteDataSource, List<String?>) _server(List<Object> steps) {
  final keys = <String?>[];
  final dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          keys.add(request.headers[IdempotentRequests.header] as String?);
          final step = steps[keys.length - 1];
          if (step is DioExceptionType) {
            return handler.reject(
              DioException(requestOptions: request, type: step),
            );
          }
          final status = step as int;
          final response = Response<dynamic>(
            requestOptions: request,
            statusCode: status,
            data: status == 201
                ? {
                    'success': true,
                    'message': 'ok',
                    'data': {
                      'id': 7,
                      'service_id': 1,
                      'status': 'pending',
                      'created_at': '2026-12-23T00:00:00Z',
                    },
                  }
                : {'success': false, 'message': 'Refused'},
          );
          status == 201
              ? handler.resolve(response)
              : handler.reject(
                  DioException(
                    requestOptions: request,
                    response: response,
                    type: DioExceptionType.badResponse,
                  ),
                );
        },
      ),
    );
  return (OrderRemoteDataSource(_FakeDioClient(dio)), keys);
}

Future<void> _ignore(Future<Object?> call) async {
  try {
    await call;
  } catch (_) {}
}

void main() {
  setUpAll(TestWidgetsFlutterBinding.ensureInitialized);

  for (final lost in <Object>[
    DioExceptionType.receiveTimeout,
    DioExceptionType.connectionError,
    502,
  ]) {
    test('booking again after $lost sends the same key', () async {
      final (orders, keys) = _server([lost, 201]);
      await _ignore(orders.createOrder(_request()));
      await _ignore(orders.createOrder(_request()));

      expect(keys.first, matches(RegExp(r'^[0-9a-f]{32}$')));
      expect(keys.last, keys.first);
    });
  }

  test('two taps at once send the same key', () async {
    final (orders, keys) = _server([201, 201]);
    await Future.wait([
      _ignore(orders.createOrder(_request())),
      _ignore(orders.createOrder(_request())),
    ]);

    expect(keys, hasLength(2));
    expect(keys.last, keys.first);
  });

  test('a new booking after a confirmed or refused one gets a new key', () async {
    final (orders, keys) = _server([201, 422, 201]);
    for (var i = 0; i < 3; i++) {
      await _ignore(orders.createOrder(_request()));
    }

    expect(keys.toSet(), hasLength(3));
  });

  test('a changed booking gets its own key', () async {
    final (orders, keys) = _server([DioExceptionType.receiveTimeout, 201]);
    await _ignore(orders.createOrder(_request()));
    await _ignore(orders.createOrder(_request(distance: 9000)));

    expect(keys.last, isNot(keys.first));
  });

  test('a lost reply tells the customer that trying again is safe', () async {
    final (orders, _) = _server([DioExceptionType.receiveTimeout]);

    await expectLater(
      orders.createOrder(_request()),
      throwsA(
        predicate(
          (e) => e.toString().contains('will not be booked twice'),
        ),
      ),
    );
  });

  test('reordering again after a lost reply sends the same key', () async {
    final (orders, keys) = _server([DioExceptionType.receiveTimeout, 201]);
    await _ignore(orders.reorderOrder(5));
    await _ignore(orders.reorderOrder(5));

    expect(keys.first, isNotNull);
    expect(keys.last, keys.first);
  });

  test('the same booking much later is a new booking', () async {
    var now = DateTime(2026, 12, 23, 9);
    final requests = IdempotentRequests(now: () => now);
    final keys = <String>[];
    Future<void> send() => requests
        .run<void>({'a': 1}, (key) async {
          keys.add(key);
          throw StateError('lost');
        }, outcomeUnknown: (_) => true)
        .catchError((_) {});

    await send();
    now = now.add(const Duration(minutes: 9));
    await send();
    now = now.add(const Duration(minutes: 1));
    await send();

    expect(keys[1], keys[0]);
    expect(keys[2], isNot(keys[0]));
  });
}
