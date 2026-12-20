import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/services/chat_agent.dart';
import 'package:lesgo/core/services/lesly/lesly_booking_bus.dart';
import 'package:lesgo/core/services/lesly/lesly_wake_word.dart';
import 'package:lesgo/data/data_source/dto/order/order_dto.dart';
import 'package:lesgo/data/data_source/dto/order/orders_response_dto.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';

class _Orders implements OrderRemoteDataSource {
  @override
  Future<OrdersResponseDto> getOrders({
    String? status,
    String? paymentStatus,
    int? serviceId,
    int perPage = 20,
    int page = 1,
  }) async => OrdersResponseDto(
    success: true,
    data: [
      OrderDto.fromJson({
        'id': 7,
        'customer_id': 1,
        'service_id': 1,
        'pickup_address': 'a',
        'pickup_lat': 18.6,
        'pickup_lng': 121.0,
        'pickup_contact_name': 'a',
        'pickup_contact_phone': '09171234567',
        'dropoff_address': 'b',
        'dropoff_lat': 18.61,
        'dropoff_lng': 121.01,
        'dropoff_contact_name': 'b',
        'dropoff_contact_phone': '09179999999',
        'discount_amount': 0,
        'status': 'pending',
        'estimated_distance_m': 1000,
        'estimated_fare': 100,
        'payment_method': 'cash',
        'payment_status': 'pending',
        'created_at': '2026-01-01T00:00:00Z',
      }),
    ],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

ChatAgent _agent() => ChatAgent(ChatAgentTools(orders: _Orders()));

void main() {
  group('spoken confirmation is only a clear yes', () {
    for (final phrase in [
      'yes', 'yes please', 'yeah sure', 'okay', 'ok go ahead', 'go ahead',
      'do it', 'confirm', 'yes, cancel it', 'oo', 'opo', 'sige po',
      'oo sige', 'tuloy mo', 'ituloy mo na', 'sige i-cancel mo na',
    ]) {
      test('yes: "$phrase"', () {
        expect(LeslyConfirmWords.isYes(phrase), isTrue);
      });
    }

    for (final phrase in [
      'not sure', 'I am not sure', 'okay wait', 'go back', 'do not do it',
      "don't", 'sure, but not yet', 'not now', 'teka muna',
      'I want to go home first', 'ok no', 'hindi muna', 'wag', 'cancel it',
      'okay how much is it', 'sige mamaya na', '',
    ]) {
      test('not a yes: "$phrase"', () {
        expect(LeslyConfirmWords.isYes(phrase), isFalse);
      });
    }

    for (final phrase in ['not sure', 'not now', 'not yet', 'okay wait', 'teka muna']) {
      test('holding back counts as no: "$phrase"', () {
        expect(LeslyConfirmWords.isNo(phrase), isTrue);
      });
    }
  });

  group('book now only on a clear instruction', () {
    for (final phrase in [
      'book now', 'book it', 'okay book it now', 'please book now',
      'can you book it now', 'i-book na', 'ibook mo na', 'sige book na',
      'place my order now', 'confirm the booking',
    ]) {
      test('books: "$phrase"', () {
        expect(LeslyBookNow.matches(phrase), isTrue);
      });
    }

    for (final phrase in [
      "don't book it", 'don’t book it yet', 'dont book now',
      'do not book now', "I can't book now", 'never book it now',
      'huwag mo muna i-book na', 'wag muna book na', 'hindi pa, book it later',
      'wait, should I book now?', 'should I book now', 'can I book now?',
      'book it tomorrow at 5pm', 'book it later', 'i-book na bukas',
      'mamaya na i-book mo na',
    ]) {
      test('does not book: "$phrase"', () async {
        var booked = 0;
        final target = LeslyBookingTarget(
          service: 'LesRide',
          book: () async => booked++,
        );
        LeslyBookingBus.instance.register(target);
        addTearDown(() => LeslyBookingBus.instance.unregister(target));

        expect(LeslyBookNow.matches(phrase), isFalse);
        final reply = await _agent().handle(phrase);
        expect(reply?.actions ?? const [], isEmpty);
        expect(reply?.links ?? const [], isEmpty);
        expect(booked, 0);
      });
    }
  });

  group('cancel is only offered when the customer asks to cancel', () {
    for (final phrase in [
      'cancel', 'cancel my order', 'please cancel my order',
      'can you cancel my order', "I don't want this anymore, cancel it",
      'pa-cancel po ng order ko', 'i-cancel mo na order ko', 'ikansela mo',
    ]) {
      test('offers: "$phrase"', () async {
        final reply = await _agent().handle(phrase);
        expect(reply!.actions.single.kind, AgentActionKind.cancelOrder);
      });
    }

    for (final phrase in [
      'why was my order cancelled?', 'bakit na-cancel ang order ko',
      'I was charged a cancellation fee', 'my order got cancelled',
      'why did you cancel my order', 'is there a fee if I cancel',
      "don't cancel my order", 'do not cancel it', 'huwag mong i-cancel',
      'wag i-cancel ang order ko',
    ]) {
      test('does not offer: "$phrase"', () async {
        final reply = await _agent().handle(phrase);
        expect(reply?.actions ?? const [], isEmpty);
      });
    }
  });
}
