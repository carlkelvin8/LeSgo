import '../../../core/utils/payment_status_utils.dart';
import 'transaction.dart';

/// What the server says an order cost, line by line.
class OrderReceipt {
  const OrderReceipt({
    required this.date,
    required this.pickup,
    required this.dropoff,
    required this.paymentMethod,
    required this.paymentStatus,
    required this.items,
    required this.charges,
    required this.total,
  });

  final String? date;
  final String pickup;
  final String dropoff;
  final String? paymentMethod;
  final PaymentStatus paymentStatus;
  final List<TransactionItem> items;

  /// Label and amount of each line; they add up to [total].
  final List<(String, double)> charges;
  final double total;

  /// Null when the reply is not a full receipt. Servers without `delivery_fee`
  /// leave the items out of the total, so their figures are not used.
  static OrderReceipt? tryParse(Object? body) {
    final data = body is Map ? body['data'] : null;
    final lines = data is Map ? data['breakdown'] : null;
    if (data is! Map || lines is! Map) return null;

    final fare = _amount(lines['delivery_fee']);
    final total = _amount(lines['total_amount']);
    if (fare == null || total == null) return null;
    final serviceFee = _amount(lines['service_fee']) ?? 0;

    return OrderReceipt(
      date: data['date']?.toString(),
      pickup: data['pickup']?.toString() ?? '',
      dropoff: data['dropoff']?.toString() ?? '',
      paymentMethod: data['payment_method']?.toString(),
      paymentStatus: PaymentStatusUtils.fromOrderPaymentStatus(
        data['payment_status']?.toString(),
      ),
      items: [
        for (final item in data['items'] is List ? data['items'] as List : [])
          if (item is Map)
            TransactionItem(
              name: item['name']?.toString() ?? '',
              quantity: _amount(item['quantity'])?.round() ?? 1,
              price: _amount(item['price']),
            ),
      ],
      charges: [
        for (final (label, amount) in [
          ('Items', _amount(lines['items_total']) ?? 0),
          ('Delivery fee', fare - serviceFee),
          ('Service fee', serviceFee),
          ('Discount', -(_amount(lines['discount']) ?? 0)),
        ])
          if (amount != 0) (label, amount),
      ],
      total: total,
    );
  }

  static double? _amount(Object? value) =>
      value == null ? null : double.tryParse(value.toString());
}
