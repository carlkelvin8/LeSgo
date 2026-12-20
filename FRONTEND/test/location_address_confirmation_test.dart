import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/utils/ph_address.dart';
import 'package:lesgo/domain/models/location/location_address.dart';

void main() {
  const pinned = PhAddress(
    block: '14',
    lot: '9',
    houseNumber: '12',
    street: 'Map Street',
    subdivision: 'Map Village',
    barangay: 'Map Barangay',
    city: 'Claveria',
    province: 'Cagayan',
    zip: '3519',
    landmark: 'Map Landmark',
  );

  test('confirmation uses edits and leaves cleared fields empty', () {
    final form = LocationAddress(
      houseNumberStreet: 'Blk 8 Lot 2 Sample Street',
      subdivisionBarangay: 'Brgy. Centro 2',
      cityProvince: 'Sanchez-Mira, Cagayan',
      zipCode: '',
      landmark: '',
    );

    expect(
      form.forConfirmation(pinned: pinned),
      const PhAddress(
        block: '8',
        lot: '2',
        street: 'Sample Street',
        barangay: 'Centro 2',
        city: 'Sanchez-Mira',
        province: 'Cagayan',
      ),
    );
  });

  test('confirmation preserves the pin structure for an unchanged street', () {
    final form = LocationAddress(
      houseNumberStreet: pinned.line1,
      subdivisionBarangay: 'Centro 2',
      cityProvince: 'Claveria, Cagayan',
      zipCode: '3519',
      landmark: 'Across the plaza',
    );

    expect(
      form.forConfirmation(pinned: pinned),
      pinned.copyWith(barangay: 'Centro 2', landmark: 'Across the plaza'),
    );
  });
}
