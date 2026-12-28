import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/domain/entities/transactions/order_receipt.dart';
import 'package:lesgo/domain/entities/transactions/transaction.dart';

Map<String, dynamic> _body(Map<String, dynamic> breakdown) => {
  'success': true,
  'data': {
    'order_id': 7,
    'date': '2026-12-23T05:00:00Z',
    'service': 'LesEat',
    'pickup': 'Claveria Public Market',
    'dropoff': 'Taggat Norte',
    'items': [
      {'name': 'Pancit', 'quantity': 2, 'price': 100, 'total': 200},
    ],
    'breakdown': breakdown,
    'payment_method': 'cash',
    'payment_status': 'paid',
  },
};

void main() {
  test('the lines on a food receipt add up to its total', () {
    final receipt = OrderReceipt.tryParse(
      _body({
        'service_fee': 15,
        'delivery_fee': 75,
        'items_total': 200,
        'discount': 20,
        'total_amount': '255.00',
      }),
    )!;

    expect(receipt.charges, [
      ('Items', 200.0),
      ('Delivery fee', 60.0),
      ('Service fee', 15.0),
      ('Discount', -20.0),
    ]);
    expect(receipt.charges.fold(0.0, (sum, line) => sum + line.$2), receipt.total);
    expect(receipt.pickup, 'Claveria Public Market');
    expect(receipt.items.single.name, 'Pancit');
    expect(receipt.paymentStatus, PaymentStatus.paid);
  });

  test('a delivery without items shows only its fare', () {
    final receipt = OrderReceipt.tryParse(
      _body({
        'service_fee': 0,
        'delivery_fee': 60.9,
        'items_total': 0,
        'discount': 0,
        'total_amount': 60.9,
      }),
    )!;

    expect(receipt.charges, [('Delivery fee', 60.9)]);
  });

  test('a receipt from a server that still totals wrongly is not used', () {
    final old = _body({
      'base_fare': 40,
      'distance_fare': 0,
      'items_total': 200,
      'total_amount': 75,
    });

    expect(OrderReceipt.tryParse(old), isNull);
    expect(OrderReceipt.tryParse('<html>'), isNull);
  });
}
