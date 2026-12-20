import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../core/utils/responsive_utils.dart';
import '../primary_button.dart';
import 'map_search_bar.dart';

/// The search bar and "Confirm location" button laid over a full-screen
/// booking map.
///
/// Choosing a place moves the pin, and the button confirms the pin, so there is
/// only ever one location to confirm. The button waits while a chosen place or
/// its address is still loading; otherwise it would confirm the previous pin.
class MapLocationPicker extends StatefulWidget {
  const MapLocationPicker({
    super.key,
    required this.isSelectingDestination,
    required this.isPinLoading,
    required this.onPlaceSelected,
    required this.onAnimateToLocation,
    required this.onConfirm,
  });

  final bool isSelectingDestination;

  /// Whether the address of the current pin is still being looked up.
  final bool isPinLoading;
  final Future<void> Function(
    LatLng location,
    String? formattedAddress,
    Map<String, String> addressComponents,
  )
  onPlaceSelected;
  final Future<void> Function(LatLng location) onAnimateToLocation;
  final Future<void> Function() onConfirm;

  @override
  State<MapLocationPicker> createState() => _MapLocationPickerState();
}

class _MapLocationPickerState extends State<MapLocationPicker> {
  bool _isResolvingPlace = false;

  @override
  Widget build(BuildContext context) {
    final isBusy = _isResolvingPlace || widget.isPinLoading;
    return Stack(
      children: [
        Positioned(
          top: ResponsiveUtils.spacing(context, 16),
          left: 0,
          right: 0,
          child: MapSearchBar(
            requirePreviewConfirmation: false,
            isSelectingDestination: widget.isSelectingDestination,
            onPlaceSelected: widget.onPlaceSelected,
            onAnimateToLocation: widget.onAnimateToLocation,
            onResolvingChanged: (resolving) =>
                setState(() => _isResolvingPlace = resolving),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 32,
          child: PrimaryButton(
            text: 'Confirm location',
            isLoading: isBusy,
            onPressed: isBusy ? null : widget.onConfirm,
          ),
        ),
      ],
    );
  }
}
