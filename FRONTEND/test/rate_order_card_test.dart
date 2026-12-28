import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/core/network/dio_client.dart';
import 'package:lesgo/data/data_source/review_remote_datasource.dart';
import 'package:lesgo/presentation/provider/tracking/live_tracking_provider.dart';
import 'package:lesgo/presentation/widgets/review/rate_order_card.dart';

class _Client implements DioClient {
  _Client(this.dio);
  @override
  final Dio dio;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late Map<String, dynamic> order;
  late int? refuseWith;
  late List<Map<String, dynamic>> sent;

  setUp(() {
    order = {'id': 32, 'status': 'completed', 'reviews_exists': false};
    refuseWith = null;
    sent = [];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            if (request.method == 'POST') {
              sent.add(Map<String, dynamic>.from(request.data as Map));
              if (refuseWith != null) {
                return handler.reject(
                  DioException.badResponse(
                    statusCode: refuseWith!,
                    requestOptions: request,
                    response: Response(
                      requestOptions: request,
                      statusCode: refuseWith,
                      data: {
                        'success': false,
                        'message': 'You have already reviewed this order.',
                      },
                    ),
                  ),
                );
              }
              return handler.resolve(
                Response(
                  requestOptions: request,
                  statusCode: 201,
                  data: {'success': true, 'data': {}},
                ),
              );
            }
            handler.resolve(
              Response(
                requestOptions: request,
                statusCode: 200,
                data: {
                  'success': true,
                  'data': request.path.contains('/orders/') ? order : [],
                },
              ),
            );
          },
        ),
      );
    getIt.registerSingleton<ReviewRemoteDataSource>(
      ReviewRemoteDataSource(_Client(dio)),
    );
  });
  tearDown(getIt.reset);

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: Scaffold(body: RateOrderCard(orderId: 32))),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a customer can rate a completed order', (tester) async {
    await open(tester);
    await tester.tap(find.text('Rate your order'));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('4 stars'));
    await tester.pump();
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(sent.single['order_id'], 32);
    expect(sent.single['overall_rating'], 4);
    expect(find.text('Rate your order'), findsNothing);
    expect(find.text('Thank you for your rating'), findsOneWidget);
  });

  testWidgets('an order that was already rated is not offered again', (
    tester,
  ) async {
    order['reviews_exists'] = true;
    await open(tester);

    expect(find.text('Rate your order'), findsNothing);
    expect(find.text('Thank you for your rating'), findsOneWidget);
  });

  testWidgets('rating it on another phone first counts as rated', (
    tester,
  ) async {
    refuseWith = 409;
    await open(tester);
    await tester.tap(find.text('Rate your order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();

    expect(find.text('Thank you for your rating'), findsOneWidget);
  });

  test('a finished order has no arrival time', () {
    final trip = LiveTrackingState(eta: 'Arriving now', orderStatus: 'picked_up');
    expect(trip.showsEta, isTrue);
    expect(trip.copyWith(orderStatus: 'completed').showsEta, isFalse);
    expect(trip.copyWith(orderStatus: 'cancelled').showsEta, isFalse);
  });
}
