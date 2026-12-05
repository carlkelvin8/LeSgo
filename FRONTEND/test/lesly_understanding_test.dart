import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lesgo/core/constants/routers/main/main_routes.dart';
import 'package:lesgo/core/services/chat_agent.dart';
import 'package:lesgo/core/services/gemini_customer_service.dart';
import 'package:lesgo/core/services/lesly/lesly_language.dart';
import 'package:lesgo/data/data_source/dto/order/order_dto.dart';
import 'package:lesgo/data/data_source/dto/order/orders_response_dto.dart';
import 'package:lesgo/data/data_source/dto/wallet/wallet_dto.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo/data/data_source/wallet_remote_datasource.dart';

OrderDto _order(int id, String status) => OrderDto.fromJson({
  'id': id,
  'customer_id': 1,
  'service_id': 1,
  'pickup_address': 'Somewhere',
  'pickup_lat': 18.6,
  'pickup_lng': 121.0,
  'pickup_contact_name': 'a',
  'pickup_contact_phone': '09171234567',
  'dropoff_address': 'Elsewhere',
  'dropoff_lat': 18.61,
  'dropoff_lng': 121.01,
  'dropoff_contact_name': 'b',
  'dropoff_contact_phone': '09179999999',
  'discount_amount': 0,
  'status': status,
  'estimated_distance_m': 1000,
  'estimated_fare': 100,
  'payment_method': 'cash',
  'payment_status': 'paid',
  'created_at': DateTime.now().toUtc().toIso8601String(),
});

class _Orders implements OrderRemoteDataSource {
  _Orders(this.orders);
  final List<OrderDto> orders;

  @override
  Future<OrdersResponseDto> getOrders({
    String? status,
    String? paymentStatus,
    int? serviceId,
    int perPage = 20,
    int page = 1,
  }) async => OrdersResponseDto(success: true, data: orders);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Wallet implements WalletRemoteDataSource {
  @override
  Future<WalletDto> getMyWallet() async => WalletDto(
    id: 1,
    userId: 1,
    balance: 5000,
    currency: 'PHP',
    createdAt: '2026-01-01T00:00:00Z',
    updatedAt: '2026-01-01T00:00:00Z',
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ChatAgent _agent([List<OrderDto> orders = const []]) =>
    ChatAgent(ChatAgentTools(orders: _Orders(orders), wallet: _Wallet()));

void main() {
  group('language detection', () {
    test('recognises Filipino and Taglish', () {
      for (final text in [
        'saan na yung order ko',
        'magkano balance ko',
        'paano mag-cancel',
        'gusto kong mag-book ng ride',
        'kumusta',
        'pa-cancel po',
      ]) {
        expect(LeslyLanguage.isFilipino(text), isTrue, reason: text);
      }
    });

    test('leaves English alone', () {
      for (final text in [
        'where is my order',
        'book a ride',
        'how do I cancel',
        'what is my balance',
        'hello',
      ]) {
        expect(LeslyLanguage.isFilipino(text), isFalse, reason: text);
      }
    });
  });

  group('how-to questions are explained, not acted on', () {
    for (final text in [
      'how do I cancel an order?',
      'how to cancel',
      'paano mag-cancel ng order?',
      'pano ba i-cancel',
    ]) {
      test(text, () async {
        final reply = await _agent([_order(7, 'pending')]).handle(text);
        expect(reply!.actions, isEmpty);
        expect(reply.text.toLowerCase(), contains('cancel'));
        expect(reply.links.single.route, MainRoutes.orderHistory);
      });
    }

    test('a how-to about booking lists the steps', () async {
      final reply = await _agent().handle('how do I book a ride?');
      expect(reply!.text, contains('book now'));
      expect(reply.text, isNot(startsWith('Opening it now')));
    });

    test('a how-to about ordering again places nothing', () async {
      final reply = await _agent([
        _order(8, 'completed'),
      ]).handle('paano umorder ulit? i mean reorder');
      expect(reply!.actions, isEmpty);
    });

    test('a direct request still offers the cancel button', () async {
      final reply = await _agent([
        _order(7, 'pending'),
      ]).handle('please cancel my order');
      expect(reply!.actions.single.kind, AgentActionKind.cancelOrder);
    });
  });

  group('replies in the customer language', () {
    test('wallet balance in Filipino', () async {
      final reply = await _agent().handle('magkano balance ko?');
      expect(reply!.text, startsWith('Ang LesPay balance mo ay'));
    });

    test('wallet balance stays English', () async {
      final reply = await _agent().handle('what is my balance?');
      expect(reply!.text, startsWith('Your LesPay balance is'));
    });

    test('casual "asan na" tracks the order', () async {
      final reply = await _agent([
        _order(9, 'in_transit'),
      ]).handle('asan na yung rider ko');
      expect(reply!.text, startsWith('Ito ang active order mo'));
    });

    test('nothing active, in Filipino', () async {
      final reply = await _agent().handle('nasan na order ko');
      expect(reply!.text, startsWith('Wala kang active na order'));
    });

    test('cancel button and wording in Filipino', () async {
      final reply = await _agent([
        _order(7, 'pending'),
      ]).handle('pa-cancel po ng order ko');
      expect(reply!.text, contains('I-tap'));
      expect(reply.actions.single.label, 'Oo, i-cancel');
      expect(reply.actions.single.detail, startsWith('I-cancel ang'));
    });

    test('booking in Filipino', () async {
      final reply = await _agent().handle('gusto kong mag-book ng ride');
      expect(reply!.text, startsWith('Binubuksan ko na'));
    });

    test('canned answers follow the language too', () async {
      final service = GeminiCustomerService(
        agent: _agent(),
        tokenProvider: () => null,
      );
      expect(await service.sendMessage('kumusta'), startsWith('Kumusta'));
      expect(
        await service.sendMessage('magkano ang pamasahe?'),
        contains('Nakadepende'),
      );
      expect(await service.sendMessage('hello'), startsWith("Hi, I'm Lesly"));
    });
  });

  // A 404 body has no "error" key, so the Gemini library reads it as an empty
  // reply instead of throwing.
  test('a missing relay is tried once, then Lesly still answers', () async {
    var calls = 0;
    final service = GeminiCustomerService(
      agent: _agent(),
      tokenProvider: () => 'token',
      relayClient: MockClient((_) async {
        calls++;
        return http.Response(
          '{"message":"The route could not be found."}',
          404,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final first = await service.sendMessage('tell me about the app');
    expect(first, isNotEmpty);
    expect(calls, 1);
  });
}
