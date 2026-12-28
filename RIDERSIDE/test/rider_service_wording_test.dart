import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/utils/api_error_mapper.dart';
import 'package:lezgo_rider/core/utils/booking_workflow.dart';
import 'package:lezgo_rider/domain/entities/rider_booking.dart';

void main() {
  RiderBooking booking(int serviceId) => RiderBooking(
    id: '1',
    serviceId: serviceId,
    restaurantName: 'x',
    address: 'x',
    category: BookingWorkflow.categoryFromServiceId(serviceId),
  );

  test('every service shows its own name', () {
    expect(
      [for (var id = 1; id <= 5; id++) booking(id).category.label],
      ['LesGo', 'LesRide', 'LesEat', 'LesBuy', 'LesTransport'],
    );
  });

  test('only LesRide talks about a passenger', () {
    List<String> titles(int serviceId) => [
      for (final status in ['accepted', 'driver_arrived_at_pickup', 'picked_up'])
        BookingWorkflow.nextActions(
          apiStatus: status,
          category: BookingWorkflow.categoryFromServiceId(serviceId),
        ).first.title,
    ];

    expect(titles(2), [
      'Arrived at pickup',
      'Passenger picked up',
      'Arrived at drop-off',
    ]);
    for (final parcelService in [1, 5]) {
      expect(titles(parcelService), [
        'Arrived at pickup',
        'Order picked up',
        'Arrived at drop-off',
      ]);
    }
  });

  test('a timeout is never shown as an exception', () {
    final error = TimeoutException(
      'Future not completed',
      const Duration(seconds: 15),
    );

    expect(ApiErrorMapper.message(error), isNot(contains('Exception')));
    expect(
      ApiErrorMapper.message(error, fallbackEn: 'Turn on GPS.', fallbackTl: 'Turn on GPS.'),
      'Turn on GPS.',
    );
  });
}
