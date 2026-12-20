import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lesgo/core/services/map_recent_search_service.dart';
import 'package:lesgo/core/utils/ph_address.dart';
import 'package:lesgo/domain/models/location/location_address.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_location_provider.dart';
import 'package:lesgo/presentation/provider/main/location/location_provider.dart';
import 'package:lesgo/presentation/provider/register/notifier/address_notifier.dart';
import 'package:lesgo/presentation/provider/register/notifier/register_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _comp(String name, List<String> types) => {
  'long_name': name,
  'types': types,
};

/// Components Google returned for "LGY Pharmacy, Semana Street" (2026-12-19).
final _pharmacy = [
  _comp('Claveria Public Market', ['premise']),
  _comp('Semana Street', ['route']),
  _comp('Claveria', ['locality', 'political']),
  _comp('Cagayan', ['administrative_area_level_2', 'political']),
  _comp('Cagayan Valley', ['administrative_area_level_1', 'political']),
  _comp('Philippines', ['country', 'political']),
  _comp('3519', ['postal_code']),
];

/// Components Google returned for a church in Buenavista: the barangay has no
/// type at all and level 1 is the province.
final _buenavista = [
  _comp('Barangay Buenavista', []),
  _comp('H4MQ+848', ['plus_code']),
  _comp('Claveria', ['locality', 'political']),
  _comp('Cagayan', ['administrative_area_level_2', 'political']),
  _comp('Cagayan', ['administrative_area_level_1', 'political']),
  _comp('3519', ['postal_code']),
];

class _Register extends StateNotifier<RegisterState> with AddressNotifier {
  _Register() : super(RegisterState());
}

const _recentText =
    'LGY Pharmacy, Semana Street, Claveria, Cagayan, Philippines';
const _pin = LatLng(18.6069788, 121.0859342);

PhAddress _parse(List<Map<String, dynamic>> comps) =>
    PhAddressParser.fromGoogleResults([
      {
        'types': ['premise'],
        'address_components': comps,
      },
    ]);

void main() {
  group('province', () {
    test('a region is not the province', () {
      expect(_parse(_pharmacy).province, 'Cagayan');
      expect(_parse(_pharmacy).city, 'Claveria');
    });

    test('level 1 is kept when it already is the province', () {
      expect(_parse(_buenavista).province, 'Cagayan');
    });

    test('Metro Manila is kept, not its district', () {
      final a = _parse([
        _comp('Quezon City', ['locality']),
        _comp('Eastern Manila District', ['administrative_area_level_2']),
        _comp('Metro Manila', ['administrative_area_level_1']),
      ]);
      expect(a.province, 'Metro Manila');
    });

    test('a region without a province leaves the province blank', () {
      final a = _parse([
        _comp('Claveria', ['locality']),
        _comp('Cagayan Valley', ['administrative_area_level_1']),
      ]);
      expect(a.province, '');
    });

    test('the place-search map follows the same rule', () {
      final map = PhAddressParser.componentMap(_pharmacy);
      expect(PhAddressParser.fromComponentMap(map).province, 'Cagayan');
      expect(PhAddressParser.fromComponentMap(map).street, 'Semana Street');
    });
  });

  test('a barangay without a type is still the barangay', () {
    expect(_parse(_buenavista).barangay, 'Barangay Buenavista');
    final map = PhAddressParser.componentMap(_buenavista);
    expect(
      PhAddressParser.fromComponentMap(map).barangay,
      'Barangay Buenavista',
    );
  });

  group('address text without components', () {
    test('a recent place keeps the store out of the barangay', () {
      final a = PhAddressParser.fromFormattedAddress(_recentText);
      expect(a.street, 'LGY Pharmacy, Semana Street');
      expect(a.barangay, '');
      expect(a.city, 'Claveria');
      expect(a.province, 'Cagayan');
    });

    for (final text in [
      'Blk 14 Lot 9, Mahogany St, Francisco Homes, Brgy. Muzon, San Jose del Monte, Bulacan 3023',
      '12 Rizal Street, Claveria',
      'Brgy. Centro 3, Claveria',
      'Claveria, Cagayan',
      'Claveria',
    ]) {
      test('"$text" loses nothing', () {
        final a = PhAddressParser.fromFormattedAddress(text);
        expect(a.full, text);
      });
    }

    test('a short street address is not mistaken for a city', () {
      final a = PhAddressParser.fromFormattedAddress(
        '12 Rizal Street, Claveria',
      );
      expect((a.street, a.city), ('12 Rizal Street', 'Claveria'));
    });

    test('blank text is empty', () {
      expect(PhAddressParser.fromFormattedAddress(' , ').isEmpty, isTrue);
    });
  });

  test('a recent place remembers its Google components', () async {
    SharedPreferences.setMockInitialValues({
      // Saved by an older app version, without components.
      'map_recent_searches':
          '[{"place_id":"old","description":"Old","latitude":1,"longitude":2}]',
    });
    final service = MapRecentSearchService(
      await SharedPreferences.getInstance(),
    );
    expect(service.getRecent().single.addressComponents, isEmpty);
    await service.addRecent(
      MapRecentPlace(
        placeId: 'p',
        description: _recentText,
        latitude: _pin.latitude,
        longitude: _pin.longitude,
        formattedAddress: 'Semana St, Claveria, 3519 Cagayan, Philippines',
        addressComponents: PhAddressParser.componentMap(_pharmacy),
      ),
    );
    final saved = service.getRecent().first;
    expect(saved.formattedAddress, startsWith('Semana St'));
    expect(
      PhAddressParser.fromComponentMap(saved.addressComponents).province,
      'Cagayan',
    );
  });

  test('every place flow classifies the same text the same way', () async {
    final lesgo = LesgoLocationNotifier();
    final lesride = LesrideLocationNotifier();
    final saved = LocationNotifier();
    final register = _Register();
    await lesgo.updatePickupWithAddress(_pin, _recentText, {});
    await lesride.updatePickupWithAddress(_pin, _recentText, {});
    await saved.updateSelectedLocationWithAddress(_pin, _recentText, {});
    await register.updateSelectedLocationWithAddress(_pin, _recentText, {});
    for (final a in [
      lesgo.state.pickupAddress!,
      lesride.state.pickupAddress!,
      saved.state.address!,
    ]) {
      expect(a.houseNumberStreet, 'LGY Pharmacy, Semana Street');
      expect(a.subdivisionBarangay, isNull);
      expect(a.cityProvince, 'Claveria, Cagayan');
    }
    final r = register.state.data.address!;
    expect((r.city, r.province, r.barangay), ('Claveria', 'Cagayan', ''));

    final components = PhAddressParser.componentMap(_pharmacy);
    await register.updateSelectedLocationWithAddress(_pin, null, components);
    expect(register.state.data.address!.province, 'Cagayan');
  });

  group('reselecting the same place', () {
    const confirmed = PhAddress(
      street: 'Semana Street',
      barangay: 'Centro 3',
      city: 'Claveria',
      province: 'Cagayan',
      landmark: 'Beside the market gate',
    );

    test('keeps what the customer typed for that pin', () async {
      final n = LesgoLocationNotifier();
      await n.updatePickupWithAddress(_pin, _recentText, {});
      n.setAddressDetails(destination: false, details: confirmed);
      await n.updatePickupWithAddress(_pin, _recentText, {});
      expect(n.state.pickupAddress!.landmark, 'Beside the market gate');
      expect(n.state.pickupAddress!.details!.barangay, 'Centro 3');

      final ride = LesrideLocationNotifier();
      await ride.updateDestinationWithAddress(_pin, _recentText, {});
      ride.setAddressDetails(destination: true, details: confirmed);
      await ride.updateDestinationWithAddress(_pin, _recentText, {});
      expect(ride.state.destinationAddress!.landmark, 'Beside the market gate');
    });

    test('a different pin never inherits the old landmark', () async {
      final n = LesgoLocationNotifier();
      await n.updatePickupWithAddress(_pin, _recentText, {});
      n.setAddressDetails(destination: false, details: confirmed);
      await n.updatePickupWithAddress(
        const LatLng(18.59, 121.13),
        'Hall, National Road, Claveria, Cagayan, Philippines',
        {},
      );
      expect(n.state.pickupAddress!.landmark, isNull);
      expect(n.state.pickupAddress!.subdivisionBarangay, isNull);
    });
  });

  group('text for the rider', () {
    test('includes the landmark the sheet promised', () {
      final a = LocationAddress.fromPh(
        const PhAddress(
          street: 'Semana Street',
          city: 'Claveria',
          landmark: 'Market gate',
        ),
      );
      expect(a.riderText, 'Semana Street, Claveria (Landmark: Market gate)');
      expect(a.toString(), 'Semana Street, Claveria');
    });

    test('never exceeds the 255 characters the API accepts', () {
      final a = LocationAddress.fromPh(
        PhAddress(street: 'A' * 200, city: 'Claveria', landmark: 'B' * 200),
      );
      expect(a.riderText.length, 255);
      expect(a.riderText, startsWith('A' * 200));
    });
  });
}
