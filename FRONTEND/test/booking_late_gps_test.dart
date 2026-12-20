import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
// The platform interfaces let these tests decide when GPS and address lookups
// answer, without a device.
// ignore: depend_on_referenced_packages
import 'package:geocoding_platform_interface/geocoding_platform_interface.dart';
// ignore: depend_on_referenced_packages
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo/data/data_source/voucher_remote_datasource.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_provider.dart';

class _Gps extends GeolocatorPlatform {
  final fixes = <Completer<Position>>[];

  @override
  Future<bool> isLocationServiceEnabled() async => true;
  @override
  Future<LocationPermission> checkPermission() async =>
      LocationPermission.always;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) {
    fixes.add(Completer());
    return fixes.last.future;
  }
}

class _Geocoding extends GeocodingPlatform {
  Completer<List<Placemark>>? pending;

  @override
  Future<List<Placemark>> placemarkFromCoordinates(
    double latitude,
    double longitude,
  ) => pending?.future ?? Future.value(const []);
}

class _Orders implements OrderRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Vouchers implements VoucherRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _here = LatLng(18.60, 121.07);
const _chosen = LatLng(18.36, 121.64);
const _parts = {
  'route': 'Mall Road',
  'sublocality': 'Centro',
  'locality': 'Aparri',
};

Position _at(LatLng p) => Position(
  latitude: p.latitude,
  longitude: p.longitude,
  timestamp: DateTime(2026),
  accuracy: 1,
  altitude: 0,
  altitudeAccuracy: 0,
  heading: 0,
  headingAccuracy: 0,
  speed: 0,
  speedAccuracy: 0,
);

typedef _Pins = ({
  LatLng? pin,
  LatLng? pickup,
  LatLng? destination,
  bool loading,
});

/// The same actions on the two bookings that start from the GPS position.
class _Booking {
  _Booking(this.name, this.locations, this.booking, this.pins);
  final String name;

  /// LesgoLocationNotifier / LesrideLocationNotifier (same method names).
  final dynamic Function(ProviderContainer) locations;

  /// LesgoNotifier / LesrideNotifier (same method names).
  final dynamic Function(ProviderContainer) booking;
  final _Pins Function(ProviderContainer) pins;
}

final _bookings = [
  _Booking(
    'LesGo',
    (c) => c.read(lesgoLocationProvider.notifier),
    (c) => c.read(lesgoProvider.notifier),
    (c) {
      final s = c.read(lesgoLocationProvider);
      return (
        pin: s.selectedLocation,
        pickup: s.pickupLocation,
        destination: s.destinationLocation,
        loading: s.isLoading,
      );
    },
  ),
  _Booking(
    'LesRide',
    (c) => c.read(lesrideLocationProvider.notifier),
    (c) => c.read(lesrideProvider.notifier),
    (c) {
      final s = c.read(lesrideLocationProvider);
      return (
        pin: s.selectedLocation,
        pickup: s.pickupLocation,
        destination: s.destinationLocation,
        loading: s.isLoading,
      );
    },
  ),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Gps gps;
  late _Geocoding geocoding;
  late ProviderContainer container;

  setUp(() {
    GeolocatorPlatform.instance = gps = _Gps();
    GeocodingPlatform.instance = geocoding = _Geocoding();
    getIt.registerSingleton<OrderRemoteDataSource>(_Orders());
    getIt.registerSingleton<VoucherRemoteDataSource>(_Vouchers());
    container = ProviderContainer();
  });
  tearDown(() async {
    container.dispose();
    await getIt.reset();
  });

  for (final b in _bookings) {
    group('${b.name}: GPS that answers', () {
      late dynamic locations;
      late dynamic booking;
      _Pins pins() => b.pins(container);

      Future<void> startGps() async {
        unawaited(locations.getCurrentLocation() as Future<void>);
        await pumpEventQueue();
        expect(gps.fixes, isNotEmpty);
      }

      setUp(() {
        locations = b.locations(container);
        booking = b.booking(container);
      });

      test('before any choice sets the pin and pickup', () async {
        await startGps();
        gps.fixes.single.complete(_at(_here));
        await pumpEventQueue();
        expect(pins(), (
          pin: _here,
          pickup: _here,
          destination: null,
          loading: false,
        ));
      });

      test('after a drop-off was chosen only fills in the pickup', () async {
        await startGps();
        booking.openDestinationSelection();
        await locations.updateDestinationWithAddress(_chosen, 'Mall', _parts);
        gps.fixes.single.complete(_at(_here));
        await pumpEventQueue();
        await booking.applyPin();

        expect(pins(), (
          pin: _chosen,
          pickup: _here,
          destination: _chosen,
          loading: false,
        ));
      });

      test('after a pickup was chosen changes nothing', () async {
        await startGps();
        booking.openPickupSelection();
        await locations.updatePickupWithAddress(_chosen, 'Mall', _parts);
        gps.fixes.single.complete(_at(_here));
        await pumpEventQueue();
        await booking.applyPin();

        expect(pins(), (
          pin: _chosen,
          pickup: _chosen,
          destination: null,
          loading: false,
        ));
      });

      test(
        'with an error cannot move a chosen pin to the default town',
        () async {
          await startGps();
          booking.openPickupSelection();
          await locations.updatePickupWithAddress(_chosen, 'Mall', _parts);
          gps.fixes.single.completeError(Exception('no signal'));
          await pumpEventQueue();

          expect(pins().pin, _chosen);
          expect(pins().pickup, _chosen);
        },
      );

      test('after the drop-off map was reopened keeps its pin', () async {
        await locations.updateDestinationWithAddress(_chosen, 'Mall', _parts);
        await startGps();
        booking.openDestinationSelection();
        gps.fixes.single.complete(_at(_here));
        await pumpEventQueue();
        await booking.applyPin();

        expect(pins(), (
          pin: _chosen,
          pickup: _here,
          destination: _chosen,
          loading: false,
        ));
      });

      test('does not end the wait for a chosen drop-off address', () async {
        await startGps();
        booking.openDestinationSelection();
        final lookup = geocoding.pending = Completer();
        unawaited(locations.updateDestination(_chosen) as Future<void>);
        geocoding.pending = null;
        gps.fixes.single.complete(_at(_here));
        await pumpEventQueue();
        expect(pins().loading, isTrue);

        lookup.complete(const []);
        await pumpEventQueue();
        expect(pins().loading, isFalse);
        expect(pins().destination, _chosen);
      });

      test('for an older request cannot replace a newer one', () async {
        await startGps();
        await startGps();
        gps.fixes.last.complete(_at(_chosen));
        await pumpEventQueue();
        gps.fixes.first.complete(_at(_here));
        await pumpEventQueue();
        expect(pins().pickup, _chosen);
      });
    });
  }
}
