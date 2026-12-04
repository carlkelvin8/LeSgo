import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/map_pins.dart';
import '../../../../../core/utils/responsive_utils.dart';

/// Where the merchant's store is: a map to tap or drag a pin on.
///
/// Used for registration and for adding/editing branches. The camera starts
/// at the saved pin, else at [fallbackCenter] (for a new branch: the store's
/// main branch), else at the phone's last known position (only if location is
/// already allowed; this never asks), else at [defaultCenter].
class MerchantLocationPinPicker extends StatefulWidget {
  const MerchantLocationPinPicker({
    super.key,
    required this.latitude,
    required this.longitude,
    required this.onLocationChanged,
    this.fallbackCenter,
    this.hasError = false,
    this.locationLookup,
  });

  final double? latitude;
  final double? longitude;
  final void Function(double latitude, double longitude) onLocationChanged;

  /// Where to look when nothing is pinned yet.
  final LatLng? fallbackCenter;
  final bool hasError;

  /// Last known position without prompting; replaced in tests.
  final Future<LatLng?> Function()? locationLookup;

  /// Claveria, Cagayan: where LeSgo operates. Only used when nothing better
  /// is known (no pin, no main branch, no location permission).
  static const LatLng defaultCenter = LatLng(18.6075, 121.0830);

  static const double pinnedZoom = 16;
  static const double browseZoom = 14;

  @override
  State<MerchantLocationPinPicker> createState() =>
      _MerchantLocationPinPickerState();
}

class _MerchantLocationPinPickerState extends State<MerchantLocationPinPicker> {
  GoogleMapController? _mapController;

  /// The merchant's pin, or null until they place one.
  LatLng? _pin;
  late final CameraPosition _initialCamera;
  bool _mapReady = false;
  Timer? _readyFallback;

  /// The map reports "created" before its tiles are drawn; it counts as ready
  /// once the camera settles, or after this long whatever happens.
  static const _maxLoadingTime = Duration(seconds: 8);

  @override
  void initState() {
    super.initState();
    _pin = _widgetPin;
    _initialCamera = _pin != null
        ? CameraPosition(target: _pin!, zoom: MerchantLocationPinPicker.pinnedZoom)
        : CameraPosition(
            target: widget.fallbackCenter ?? MerchantLocationPinPicker.defaultCenter,
            zoom: MerchantLocationPinPicker.browseZoom,
          );
    if (_pin == null && widget.fallbackCenter == null) _centerOnLastKnownPosition();
    // Started here, not in onMapCreated: if the native map never comes up,
    // the spinner must still stop rather than turn forever.
    _readyFallback = Timer(_maxLoadingTime, _markReady);
  }

  @override
  void dispose() {
    _readyFallback?.cancel();
    super.dispose();
  }

  void _markReady() {
    _readyFallback?.cancel();
    if (mounted && !_mapReady) setState(() => _mapReady = true);
  }

  LatLng? get _widgetPin => widget.latitude != null && widget.longitude != null
      ? LatLng(widget.latitude!, widget.longitude!)
      : null;

  @override
  void didUpdateWidget(covariant MerchantLocationPinPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = _widgetPin;
    // A pin the merchant just placed comes straight back from the parent:
    // leave the camera where they put it. Only move for outside changes
    // (e.g. a saved branch finishing loading).
    if (incoming == null || incoming == _pin) return;
    setState(() => _pin = incoming);
    _mapController?.animateCamera(CameraUpdate.newLatLng(incoming));
  }

  Future<void> _centerOnLastKnownPosition() async {
    final lookup = widget.locationLookup ?? _lastKnownPosition;
    final position = await lookup();
    if (!mounted || position == null || _pin != null) return;
    await _mapController?.moveCamera(
      CameraUpdate.newLatLngZoom(position, MerchantLocationPinPicker.browseZoom),
    );
  }

  static Future<LatLng?> _lastKnownPosition() async {
    try {
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.always &&
          permission != LocationPermission.whileInUse) {
        return null;
      }
      final last = await Geolocator.getLastKnownPosition();
      return last == null ? null : LatLng(last.latitude, last.longitude);
    } catch (_) {
      return null;
    }
  }

  void _place(LatLng latLng) {
    setState(() => _pin = latLng);
    widget.onLocationChanged(latLng.latitude, latLng.longitude);
  }

  Future<void> _useCurrentLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        _showMessage('Turn on location services to use your current position.');
        return;
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        _showMessage('Location permission is required to pin your restaurant.');
        return;
      }
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      );
      if (!mounted) return;
      final location = LatLng(position.latitude, position.longitude);
      _place(location);
      await _mapController?.animateCamera(
        CameraUpdate.newLatLngZoom(location, MerchantLocationPinPicker.pinnedZoom),
      );
    } catch (_) {
      _showMessage('Could not get current location. Tap the map instead.');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final pin = _pin;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Pin restaurant location on map',
                style: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: ResponsiveUtils.fontSize(context, 14),
                  fontWeight: FontWeight.w600,
                  color: context.txt(Colors.black87),
                ),
              ),
            ),
            TextButton.icon(
              onPressed: _useCurrentLocation,
              icon: const Icon(Icons.my_location, size: 18),
              label: const Text('Use my location'),
            ),
          ],
        ),
        SizedBox(height: ResponsiveUtils.spacing(context, 8)),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 240,
            child: Stack(
              children: [
                GoogleMap(
                  initialCameraPosition: _initialCamera,
                  // The map sits in a scrolling form: let it own pinch, pan
                  // and double-tap, or the page scroll fights the zoom.
                  gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
                    Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
                  },
                  onMapCreated: (controller) => _mapController = controller,
                  onCameraIdle: _markReady,
                  onTap: _place,
                  myLocationButtonEnabled: false,
                  zoomControlsEnabled: false,
                  mapToolbarEnabled: false,
                  markers: {
                    if (pin != null)
                      Marker(
                        markerId: const MarkerId('restaurant_pin'),
                        position: pin,
                        icon: MapPins.icon(MapPinKind.store),
                        anchor: MapPins.anchor,
                        draggable: true,
                        onDragEnd: _place,
                      ),
                  },
                ),
                // Until the map is ready it is a blank grey box; say so.
                if (!_mapReady) const Positioned.fill(child: _MapLoading()),
                if (_mapReady && pin == null)
                  const Positioned(
                    top: 10,
                    left: 10,
                    right: 60,
                    child: IgnorePointer(child: _MapHint('Tap the map to drop your store pin')),
                  ),
                Positioned(
                  right: 8,
                  bottom: 8,
                  child: _ZoomButtons(
                    onZoomIn: () => _mapController?.animateCamera(CameraUpdate.zoomIn()),
                    onZoomOut: () => _mapController?.animateCamera(CameraUpdate.zoomOut()),
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: ResponsiveUtils.spacing(context, 6)),
        if (widget.hasError)
          Text(
            'Please pin your restaurant location on the map.',
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: ResponsiveUtils.fontSize(context, 12),
              color: Colors.red.shade700,
            ),
          )
        else if (pin != null)
          Text(
            'Pinned: ${pin.latitude.toStringAsFixed(5)}, ${pin.longitude.toStringAsFixed(5)}',
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: ResponsiveUtils.fontSize(context, 11),
              color: context.sub(Colors.grey.shade600),
            ),
          ),
      ],
    );
  }
}

class _MapLoading extends StatelessWidget {
  const _MapLoading();

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: context.surf(const Color(0xFFF1EDF5)),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFF5F2D82)),
            ),
            const SizedBox(height: 10),
            Text(
              'Loading map…',
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: 12,
                color: context.sub(Colors.grey.shade700),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MapHint extends StatelessWidget {
  const _MapHint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: context.surf(Colors.white).withValues(alpha: 0.94),
          borderRadius: BorderRadius.circular(8),
          boxShadow: const [BoxShadow(color: Color(0x22000000), blurRadius: 4)],
        ),
        child: Text(
          text,
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: context.txt(Colors.black87),
          ),
        ),
      ),
    );
  }
}

class _ZoomButtons extends StatelessWidget {
  const _ZoomButtons({required this.onZoomIn, required this.onZoomOut});

  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: context.surf(Colors.white),
      elevation: 3,
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(context, Icons.add, 'Zoom in', onZoomIn),
          Container(width: 40, height: 1, color: context.brd(Colors.grey.shade300)),
          _button(context, Icons.remove, 'Zoom out', onZoomOut),
        ],
      ),
    );
  }

  Widget _button(BuildContext context, IconData icon, String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 40,
          height: 40,
          child: Icon(icon, size: 22, color: context.txt(Colors.black87)),
        ),
      ),
    );
  }
}
