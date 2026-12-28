import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/domain/models/rider_order.dart';
import 'package:lezgo_rider/presentation/provider/main/riderside/rider_orders_state.dart';

RiderOrder order(String status, {int driver = 5, int id = 42}) =>
    RiderOrder.fromJson({
  'id': id,
  'status': status,
  'driver_id': driver,
  'service_id': 1,
});

void main() {
  for (final status in ['cancelled', 'completed']) {
    test('$status server order removes stale active booking', () {
      expect(
        reconcileActiveOrders([order(status)], order('accepted'), 5),
        isEmpty,
      );
    });
  }

  test('reassignment removes the previous rider active booking', () {
    expect(
      reconcileActiveOrders(
        [order('accepted', driver: 9)],
        order('accepted'),
        5,
      ),
      isEmpty,
    );
  });

  test('paginated response preserves missing locally accepted booking', () {
    final current = order('accepted');
    expect(reconcileActiveOrders([], current, 5), [current]);
  });

  test('cached booking belonging to a different rider is never restored', () {
    expect(reconcileActiveOrders([order('accepted')], null, 9), isEmpty);
    expect(reconcileActiveOrders([order('accepted')], null, null), isEmpty);
  });

  test('fresh status replaces old status without duplicating the booking', () {
    final fresh = order('picked_up');
    expect(reconcileActiveOrders([fresh], order('accepted'), 5), [fresh]);
  });

  test('a newer booking never replaces the one being delivered', () {
    final active = reconcileActiveOrders(
      [order('accepted', id: 43), order('picked_up')],
      order('accepted'),
      5,
    );

    expect(active.map((o) => o.id), [42, 43]);
    expect(active.first.status, 'picked_up');
  });

  test('after a restart the older booking comes first', () {
    final active = reconcileActiveOrders(
      [order('accepted', id: 43), order('accepted')],
      null,
      5,
    );

    expect(active.map((o) => o.id), [42, 43]);
  });

  test('the next booking takes over once the current one is finished', () {
    final active = reconcileActiveOrders(
      [order('accepted', id: 43), order('completed')],
      order('picked_up'),
      5,
    );

    expect(active.map((o) => o.id), [43]);
  });

  test('finished action clears its order id', () {
    final state = RiderOrdersState(
      action: RiderOrderAction.accepting,
      actionOrderId: 42,
    );
    expect(state.copyWith(action: RiderOrderAction.none).actionOrderId, isNull);
  });
}
