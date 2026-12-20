import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../core/constants/map_styles.dart';
import '../../../../core/services/address_geocoder.dart';
import '../../../../core/utils/booking_geo_utils.dart';
import '../../../../core/utils/lesbuy_dropoff.dart';
import '../../../../core/utils/map_pins.dart';
import '../../../../core/utils/ph_address.dart';
import '../../../../core/utils/validators.dart';
import '../../../../data/data_source/dto/order/create_order_request_dto.dart';
import '../../../../domain/models/location/location_address.dart';
import '../../address/delivery_address_picker.dart';
import '../../global/googlemaps/map_search_bar.dart';
import '../../location/address_details_sheet.dart';
import '../leseat/checkout/delivery_address_section.dart';

class LesbuyDropoffSection extends StatelessWidget {
  const LesbuyDropoffSection({
    super.key,
    required this.dropoff,
    required this.selection,
    required this.onSelected,
    this.enabled = true,
  });

  final OrderAddressDto? dropoff;
  final LesbuyDropoff? selection;
  final ValueChanged<LesbuyDropoff> onSelected;
  final bool enabled;

  Future<void> _pinDropoff(BuildContext context) async {
    final result = await Navigator.of(context).push<LesbuyDropoff>(
      MaterialPageRoute(
        builder: (_) => LesbuyDropoffMap(
          initialCenter: BookingGeoUtils.resolveCoords(
            lat: dropoff?.lat,
            lng: dropoff?.lng,
          ),
          existing: selection?.pin == null ? null : selection,
        ),
      ),
    );
    if (context.mounted && result != null) {
      onSelected(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DeliveryAddressSection(
          address: dropoff?.address ?? '',
          onTap: !enabled
              ? null
              : dropoff == null
              ? () => _pinDropoff(context)
              : () => showDeliveryAddressPicker(
                  context,
                  selectForAccount: false,
                  onSelected: (sheetContext, address) {
                    Navigator.of(sheetContext).pop();
                    onSelected(LesbuyDropoff.saved(address.id));
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextButton.icon(
            onPressed: enabled ? () => _pinDropoff(context) : null,
            icon: const Icon(Icons.pin_drop_outlined),
            label: Text(
              selection?.pin == null
                  ? 'Pin drop-off on map'
                  : 'Edit drop-off pin',
            ),
          ),
        ),
      ],
    );
  }
}

/// Returns a drop-off for this order only. This screen never writes an address.
class LesbuyDropoffMap extends StatefulWidget {
  const LesbuyDropoffMap({
    super.key,
    required this.initialCenter,
    this.existing,
    this.geocoder,
  });

  final LatLng initialCenter;

  /// The pinned drop-off being edited, if any.
  final LesbuyDropoff? existing;
  final AddressGeocoder? geocoder;

  @override
  State<LesbuyDropoffMap> createState() => _LesbuyDropoffMapState();
}

class _LesbuyDropoffMapState extends State<LesbuyDropoffMap> {
  final _form = GlobalKey<FormState>();
  late final _geocoder = widget.geocoder ?? AddressGeocoder();
  late final _name = TextEditingController(
    text: widget.existing?.pin?.contactName,
  );
  late final _phone = TextEditingController(
    text: widget.existing?.pin?.contactPhone,
  );
  GoogleMapController? _map;
  LatLng? _pin;
  PhAddress _details = const PhAddress();
  int _lookup = 0;
  bool _loadingAddress = false;

  /// A chosen place is still loading, so [_pin] is the previous one.
  bool _resolvingPlace = false;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    final pin = existing?.pin;
    if (pin == null) return;
    _pin = LatLng(pin.lat, pin.lng);
    _details =
        existing!.details ?? PhAddressParser.fromFormattedAddress(pin.address);
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _map?.dispose();
    super.dispose();
  }

  /// Moves the pin and works out its address: from the searched [place] when it
  /// says more than the city, otherwise from the map.
  Future<void> _selectPin(LatLng point, [LocationAddress? place]) async {
    if (!mounted ||
        !BookingGeoUtils.hasValidCoords(point.latitude, point.longitude)) {
      return;
    }
    final request = ++_lookup;
    final known = place?.asPh ?? const PhAddress();
    setState(() {
      _pin = point;
      _details = known;
      _loadingAddress = known.isCityLevelOnly;
    });
    if (!known.isCityLevelOnly) return;

    final found = await _geocoder.reverse(point);
    if (!mounted || request != _lookup) return;
    setState(() {
      _details = found ?? known;
      _loadingAddress = false;
    });
  }

  Future<void> _confirm() async {
    final pin = _pin;
    if (pin == null || !_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final confirmed = await AddressDetailsSheet.show(
      context,
      initial: _details,
      title: 'Confirm drop-off address',
    );
    if (confirmed == null || !mounted) return;
    Navigator.of(context).pop(
      LesbuyDropoff.pinned(
        OrderAddressDto(
          address: LocationAddress.fromPh(confirmed).riderText,
          lat: pin.latitude,
          lng: pin.longitude,
          contactName: _name.text.trim(),
          contactPhone: _phone.text.trim(),
        ),
        details: confirmed,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pin = _pin;
    return Scaffold(
      appBar: AppBar(title: const Text('Pin delivery drop-off')),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  GoogleMap(
                    style: MapStyles.darkIfDark(context),
                    initialCameraPosition: CameraPosition(
                      target: widget.initialCenter,
                      zoom: 16,
                    ),
                    onMapCreated: (map) => _map = map,
                    onTap: (point) {
                      FocusScope.of(context).unfocus();
                      _selectPin(point);
                    },
                    markers: {
                      if (pin != null)
                        Marker(
                          markerId: const MarkerId('lesbuy_dropoff'),
                          position: pin,
                          icon: MapPins.icon(MapPinKind.destination),
                          anchor: MapPins.anchor,
                          draggable: true,
                          onDragEnd: _selectPin,
                        ),
                    },
                    mapToolbarEnabled: false,
                    myLocationButtonEnabled: false,
                  ),
                  Positioned(
                    top: 12,
                    left: 12,
                    right: 12,
                    child: MapSearchBar(
                      isSelectingDestination: true,
                      requirePreviewConfirmation: false,
                      showSavedAddresses: false,
                      onResolvingChanged: (resolving) =>
                          setState(() => _resolvingPlace = resolving),
                      onPlaceSelected: (point, address, components) {
                        if (!mounted) return;
                        _selectPin(
                          point,
                          LocationAddress.fromPlace(
                            formattedAddress: address,
                            components: components,
                          ),
                        );
                        _map?.animateCamera(
                          CameraUpdate.newLatLngZoom(point, 17),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .42,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Form(
                  key: _form,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        pin == null
                            ? 'Search for a place or tap the map to set the drop-off pin.'
                            : _loadingAddress
                            ? 'Finding the address for this pin…'
                            : _details.isEmpty
                            ? 'No address found for this pin. You can type it in the next step.'
                            : _details.full,
                      ),
                      if (pin != null) ...[
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: _name,
                          maxLength: 255,
                          textCapitalization: TextCapitalization.words,
                          textInputAction: TextInputAction.next,
                          decoration: const InputDecoration(
                            labelText: 'Recipient name (optional)',
                            counterText: '',
                          ),
                        ),
                        TextFormField(
                          controller: _phone,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'Recipient phone (optional)',
                            helperText:
                                'Leave blank to use your own name and number.',
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? null
                              : Validators.phone(value),
                        ),
                      ],
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed:
                            pin == null || _loadingAddress || _resolvingPlace
                            ? null
                            : _confirm,
                        child: const Text('Use this drop-off'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
