import '../../../core/utils/ph_address.dart';

class LocationAddress {
  final String? houseNumberStreet;
  final String? subdivisionBarangay;
  final String? cityProvince;
  final String? zipCode;
  final String? landmark;
  final bool isDefault;

  /// The detailed pieces (block, lot, street, subdivision, barangay, city,
  /// province, ZIP) when known, so the address can be re-edited exactly.
  final PhAddress? details;

  LocationAddress({
    this.houseNumberStreet,
    this.subdivisionBarangay,
    this.cityProvince,
    this.zipCode,
    this.landmark,
    this.isDefault = false,
    this.details,
  });

  /// Builds the address from detailed parts. The older single-line fields are
  /// filled too so everything that reads them keeps working.
  factory LocationAddress.fromPh(PhAddress p, {bool isDefault = false}) {
    String? n(String s) => s.trim().isEmpty ? null : s.trim();
    final brgy = p.barangay.trim().isEmpty
        ? null
        : PhAddress(barangay: p.barangay).line2;
    return LocationAddress(
      houseNumberStreet: n(p.line1),
      subdivisionBarangay: brgy,
      cityProvince: n(
        [
          p.city.trim(),
          p.province.trim(),
        ].where((e) => e.isNotEmpty).join(', '),
      ),
      zipCode: n(p.zip),
      landmark: n(p.landmark),
      isDefault: isDefault,
      details: p,
    );
  }

  /// Builds the address of a place picked from search, recents or the address
  /// book. Google's components win; plain text is only read without them.
  /// Returns null when neither says anything.
  static LocationAddress? fromPlace({
    String? formattedAddress,
    Map<String, String>? components,
  }) {
    final ph = components != null && components.isNotEmpty
        ? PhAddressParser.fromComponentMap(
            components,
            formattedAddress: formattedAddress,
          )
        : PhAddressParser.fromFormattedAddress(formattedAddress ?? '');
    return ph.isEmpty ? null : LocationAddress.fromPh(ph);
  }

  /// This address, keeping what [previous] knew about the same pin (such as a
  /// typed landmark) where this one is blank.
  LocationAddress filledFrom(LocationAddress? previous) => previous == null
      ? this
      : LocationAddress.fromPh(asPh.filledFrom(previous.asPh));

  /// The detailed pieces, rebuilt from the older single-line fields when this
  /// address was not created from details.
  PhAddress get asPh {
    final d = details;
    if (d != null) return d;
    final cityParts = (cityProvince ?? '')
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    var barangay = (subdivisionBarangay ?? '').trim();
    barangay = barangay.replaceFirst(
      RegExp(r'^(barangay|brgy\.?)\s*', caseSensitive: false),
      '',
    );
    return PhAddress(
      street: (houseNumberStreet ?? '').trim(),
      barangay: barangay,
      city: cityParts.isNotEmpty ? cityParts.first : '',
      province: cityParts.length > 1 ? cityParts.sublist(1).join(', ') : '',
      zip: (zipCode ?? '').trim(),
      landmark: (landmark ?? '').trim().startsWith('Coordinates:')
          ? ''
          : (landmark ?? '').trim(),
    );
  }

  /// Builds the confirmation fields from the current form, retaining the
  /// pin's split street details when the displayed street line still matches.
  PhAddress forConfirmation({PhAddress? pinned}) {
    final form = asPh;
    if (pinned != null && form.street == pinned.line1) {
      return form.copyWith(
        block: pinned.block,
        lot: pinned.lot,
        houseNumber: pinned.houseNumber,
        street: pinned.street,
        subdivision: pinned.subdivision,
      );
    }

    final street = PhAddressParser.extractBlockLot(form.street);
    return form.copyWith(
      block: street.block,
      lot: street.lot,
      street: street.rest,
    );
  }

  LocationAddress copyWith({
    String? houseNumberStreet,
    String? subdivisionBarangay,
    String? cityProvince,
    String? zipCode,
    String? landmark,
    bool? isDefault,
    PhAddress? details,
  }) {
    return LocationAddress(
      houseNumberStreet: houseNumberStreet ?? this.houseNumberStreet,
      subdivisionBarangay: subdivisionBarangay ?? this.subdivisionBarangay,
      cityProvince: cityProvince ?? this.cityProvince,
      zipCode: zipCode ?? this.zipCode,
      landmark: landmark ?? this.landmark,
      isDefault: isDefault ?? this.isDefault,
      details: details ?? this.details,
    );
  }

  static const _maxOrderAddress = 255;

  /// What an order carries to the rider: the address plus the landmark, within
  /// the API's limit. The address itself is never shortened to fit a landmark.
  String get riderText {
    final address = toString();
    final mark = asPh.landmark.trim();
    final text = mark.isEmpty
        ? address
        : address.isEmpty
        ? mark
        : '$address (Landmark: $mark)';
    return text.length <= _maxOrderAddress
        ? text
        : text.substring(0, _maxOrderAddress);
  }

  /// Human-readable address. Used wherever an address is sent to the API or
  /// shown as text, so it must never fall back to "Instance of ...".
  @override
  String toString() {
    final parts = <String>[
      for (final p in [houseNumberStreet, subdivisionBarangay, cityProvince])
        if (p != null && p.trim().isNotEmpty) p.trim(),
    ];
    final text = parts.join(', ');
    final zip = zipCode?.trim() ?? '';
    // Append the ZIP once, only when it isn't already in the text.
    if (zip.isNotEmpty && text.isNotEmpty && !text.contains(zip)) {
      return '$text $zip';
    }
    return text;
  }
}
