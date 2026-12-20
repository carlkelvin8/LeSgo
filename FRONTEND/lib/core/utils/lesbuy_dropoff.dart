import '../../data/data_source/dto/address/address_dto.dart';
import '../../data/data_source/dto/order/create_order_request_dto.dart';
import 'address_text_utils.dart';
import 'booking_geo_utils.dart';
import 'ph_address.dart';

/// A saved or one-time drop-off, resolved to the existing inline order address.
class LesbuyDropoff {
  const LesbuyDropoff.saved(int id) : savedId = id, pin = null, details = null;
  const LesbuyDropoff.pinned(OrderAddressDto address, {this.details})
    : pin = address,
      savedId = null;

  final int? savedId;
  final OrderAddressDto? pin;

  /// The confirmed parts behind [pin]'s text, so the pin can be edited again.
  final PhAddress? details;

  static OrderAddressDto? resolve({
    LesbuyDropoff? selection,
    required List<AddressDto> addresses,
    AddressDto? fallback,
  }) {
    final pinned = selection?.pin;
    if (pinned != null) return isValid(pinned) ? pinned : null;

    var chosen = fallback;
    final savedId = selection?.savedId;
    if (savedId != null) {
      for (final address in addresses) {
        if (address.id == savedId) {
          chosen = address;
          break;
        }
      }
    }
    if (chosen == null) return null;
    final address = OrderAddressDto(
      address: joinAddressParts([chosen.addressLine1, chosen.addressLine2]),
      lat: chosen.latitude,
      lng: chosen.longitude,
      contactName: chosen.contactName,
      contactPhone: chosen.contactPhone,
    );
    return isValid(address) ? address : null;
  }

  static bool isValid(OrderAddressDto address) =>
      address.address.trim().isNotEmpty &&
      address.address.trim().length <= 255 &&
      BookingGeoUtils.hasValidCoords(address.lat, address.lng);

  static OrderAddressDto forOrder(
    OrderAddressDto dropoff, {
    required String? name,
    required String? phone,
  }) => OrderAddressDto(
    address: dropoff.address.trim(),
    lat: dropoff.lat,
    lng: dropoff.lng,
    contactName: _nonBlank(dropoff.contactName) ?? _nonBlank(name),
    contactPhone: _nonBlank(dropoff.contactPhone) ?? _nonBlank(phone),
  );

  static String? _nonBlank(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();
}
