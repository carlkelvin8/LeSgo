import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/utils/rider_commission_utils.dart';
import 'package:lezgo_rider/core/utils/rider_earnings_utils.dart';

void main() {
  test('tier aliases and rates match the server', () {
    expect(RiderCommissionUtils.rateForPackage('basic'), 0.70);
    expect(RiderCommissionUtils.rateForPackage('premium'), 0.80);
    expect(RiderCommissionUtils.rateForPackage('advanced'), 0.80);
    expect(RiderCommissionUtils.rateForPackage('elite'), 0.90);
    expect(RiderCommissionUtils.rateForPackage('employee'), 1.0);
    expect(RiderCommissionUtils.rateForPackage(null), 0.70);
  });

  test('completed order earnings use the share the server recorded', () {
    final order = <String, dynamic>{
      'id': 1,
      'status': 'completed',
      'estimated_fare': 40,
      'actual_fare': 40,
      'driver_share': 36,
    };
    // Even if the rider's current rate differs, the recorded share wins.
    expect(
      RiderEarningsUtils.earningsForOrder(order, commissionRate: 0.70),
      36,
    );
  });
}
