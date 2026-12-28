import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'lesride_location_provider.dart';
import '../../../../core/utils/api_error_mapper.dart';
import '../../../../core/utils/snackbar_utils.dart';
import '../../../../core/constants/routers/app_router.dart';
import '../../../../core/constants/routers/booking/booking_routes.dart';
import '../../../../core/di/injection.dart';
import '../../../../data/data_source/order_remote_datasource.dart';
import '../../../../data/data_source/dto/order/create_order_request_dto.dart';
import '../../../../domain/entities/booking/lesride_vehicle_option.dart';
import '../profile/profile_provider.dart';
import '../../../../core/services/service_area_checker.dart';
import '../../../../core/utils/booking_checkout_payment.dart';
import '../../../../core/utils/network_guard.dart';
import '../../../../core/utils/active_order_limit_guard.dart';
import '../../../../core/utils/voucher_service_utils.dart';
import '../../../widgets/widgets.dart';

class LesrideState {
  final bool isFullscreen;
  final String paymentMethod;
  final bool selectingDestination;
  final bool pendingFit;
  final bool shouldCollapseAfterFullscreen;
  final bool isBooking;
  final LesrideVehicleOption selectedVehicle;
  final FareBreakdownResult? fareEstimate;
  final bool isLoadingFare;
  final String? fareError;

  LesrideState({
    this.isFullscreen = false,
    this.paymentMethod = 'cash',
    this.selectingDestination = false,
    this.pendingFit = false,
    this.shouldCollapseAfterFullscreen = false,
    this.isBooking = false,
    this.selectedVehicle = LesrideVehicleOption.tricycle,
    this.fareEstimate,
    this.isLoadingFare = false,
    this.fareError,
  });

  LesrideState copyWith({
    bool? isFullscreen,
    String? paymentMethod,
    bool? selectingDestination,
    bool? pendingFit,
    bool? shouldCollapseAfterFullscreen,
    bool? isBooking,
    LesrideVehicleOption? selectedVehicle,
    FareBreakdownResult? fareEstimate,
    bool clearFareEstimate = false,
    bool? isLoadingFare,
    String? fareError,
    bool clearFareError = false,
  }) {
    return LesrideState(
      isFullscreen: isFullscreen ?? this.isFullscreen,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      selectingDestination: selectingDestination ?? this.selectingDestination,
      pendingFit: pendingFit ?? this.pendingFit,
      shouldCollapseAfterFullscreen:
          shouldCollapseAfterFullscreen ?? this.shouldCollapseAfterFullscreen,
      isBooking: isBooking ?? this.isBooking,
      selectedVehicle: selectedVehicle ?? this.selectedVehicle,
      fareEstimate: clearFareEstimate
          ? null
          : (fareEstimate ?? this.fareEstimate),
      isLoadingFare: isLoadingFare ?? this.isLoadingFare,
      fareError: clearFareError ? null : (fareError ?? this.fareError),
    );
  }
}

class LesrideNotifier extends StateNotifier<LesrideState> {
  final Ref _ref;
  int _fareRequestId = 0;
  GoogleMapController? _mainMapController;
  GoogleMapController? _overlayMapController;
  static const double _sheetMin = 0.04;
  static const double _sheetMax = 0.55;
  static const double _sheetDefault =
      0.28; // Default initial size - shows more map

  LesrideNotifier(this._ref) : super(LesrideState());

  void setMapController(GoogleMapController? controller) {
    _mainMapController = controller;
    if (controller != null) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => fitBoundsOrSelected(),
      );
    }
  }

  void setOverlayMapController(GoogleMapController? controller) {
    _overlayMapController = controller;
  }

  GoogleMapController? get mapController => _mainMapController;
  GoogleMapController? get overlayMapController => _overlayMapController;

  double get sheetMin => _sheetMin;
  double get sheetMax => _sheetMax;
  double get sheetDefault => _sheetDefault;

  Future<void> initialize() async {
    _fareRequestId++;
    state = LesrideState();
    final notifier = _ref.read(lesrideLocationProvider.notifier);
    notifier.reset();
    await notifier.getCurrentLocation();
  }

  void cleanup() {
    _fareRequestId++;
    _mainMapController?.dispose();
    _mainMapController = null;
    _overlayMapController?.dispose();
    _overlayMapController = null;
    // Note: We don't reset the location provider here to avoid lifecycle conflicts.
    // The provider state can persist, and initialize() will reset it when the screen is opened again.
  }

  Future<void> fitBoundsOrSelected() async {
    final state = _ref.read(lesrideLocationProvider);
    final controller = _mainMapController;
    if (controller == null) return;

    final points = <LatLng>[];
    final pickup = state.pickupLocation;
    final dest = state.destinationLocation;
    final selected = state.selectedLocation;
    if (pickup != null) points.add(pickup);
    if (dest != null) points.add(dest);

    if (points.length >= 2) {
      double minLat = points.first.latitude, maxLat = points.first.latitude;
      double minLng = points.first.longitude, maxLng = points.first.longitude;
      for (final p in points.skip(1)) {
        if (p.latitude < minLat) minLat = p.latitude;
        if (p.latitude > maxLat) maxLat = p.latitude;
        if (p.longitude < minLng) minLng = p.longitude;
        if (p.longitude > maxLng) maxLng = p.longitude;
      }
      if (minLat == maxLat) {
        minLat -= 0.0005;
        maxLat += 0.0005;
      }
      if (minLng == maxLng) {
        minLng -= 0.0005;
        maxLng += 0.0005;
      }
      final bounds = LatLngBounds(
        southwest: LatLng(minLat, minLng),
        northeast: LatLng(maxLat, maxLng),
      );
      try {
        await controller.animateCamera(
          CameraUpdate.newLatLngBounds(bounds, 140),
        );
      } on StateError {
        // Controller was used after its GoogleMap was disposed; ignore safely.
      } catch (_) {
        await Future.delayed(const Duration(milliseconds: 80));
        try {
          await controller.animateCamera(
            CameraUpdate.newLatLngBounds(bounds, 140),
          );
        } catch (_) {
          // If it still fails, give up silently.
        }
      }
    } else {
      final target = dest ?? pickup ?? selected;
      if (target != null) {
        try {
          await controller.animateCamera(CameraUpdate.newLatLng(target));
        } catch (_) {
          // Ignore if controller is no longer attached.
        }
      }
    }
  }

  Future<void> useCurrentLocation() async {
    await _ref.read(lesrideLocationProvider.notifier).getCurrentLocation();
    animateToSelected();
  }

  void toggleFullscreen() {
    state = state.copyWith(isFullscreen: !state.isFullscreen);

    if (!state.isFullscreen) {
      state = state.copyWith(
        shouldCollapseAfterFullscreen: true,
        pendingFit: true,
      );
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => fitBoundsOrSelected(),
      );
    }
  }

  Future<void> onMapTap(LatLng latLng) async {
    if (!state.isFullscreen) {
      // The small map never moves a pin; it only opens the first selection.
      if (_ref.read(lesrideLocationProvider).destinationLocation == null) {
        openDestinationSelection();
      }
      return;
    }

    if (state.selectingDestination) {
      await _ref
          .read(lesrideLocationProvider.notifier)
          .updateDestination(latLng);
    } else {
      await _ref.read(lesrideLocationProvider.notifier).updatePickup(latLng);
    }
    animateToSelected();
  }

  Future<void> animateToSelected() async {
    final selected = _ref.read(lesrideLocationProvider).selectedLocation;
    final controller = _mainMapController;
    if (controller != null && selected != null) {
      try {
        await controller.animateCamera(CameraUpdate.newLatLng(selected));
      } catch (_) {
        // Safe-guard against controller tied to a disposed map.
      }
    }
  }

  Future<void> animateOverlayToLocation(LatLng location) async {
    final controller = _overlayMapController;
    if (controller != null) {
      try {
        await controller.animateCamera(
          CameraUpdate.newLatLngZoom(location, 16.0),
        );
      } catch (_) {
        // Safe-guard against controller tied to a disposed map.
      }
    }
  }

  Future<void> updateCamera(LesrideLocationState locationState) async {
    final controller = _mainMapController;
    if (controller == null) return;
    final pickup = locationState.pickupLocation;
    final dest = locationState.destinationLocation;
    if (pickup != null && dest != null) {
      final southwest = LatLng(
        pickup.latitude < dest.latitude ? pickup.latitude : dest.latitude,
        pickup.longitude < dest.longitude ? pickup.longitude : dest.longitude,
      );
      final northeast = LatLng(
        pickup.latitude > dest.latitude ? pickup.latitude : dest.latitude,
        pickup.longitude > dest.longitude ? pickup.longitude : dest.longitude,
      );
      try {
        await controller.animateCamera(
          CameraUpdate.newLatLngBounds(
            LatLngBounds(southwest: southwest, northeast: northeast),
            100,
          ),
        );
      } catch (_) {
        // Controller no longer valid; ignore.
      }
    } else if (pickup != null) {
      try {
        await controller.animateCamera(CameraUpdate.newLatLng(pickup));
      } catch (_) {}
    } else if (dest != null) {
      try {
        await controller.animateCamera(CameraUpdate.newLatLng(dest));
      } catch (_) {}
    } else if (locationState.selectedLocation != null) {
      try {
        await controller.animateCamera(
          CameraUpdate.newLatLng(locationState.selectedLocation!),
        );
      } catch (_) {}
    }
  }

  void openMapSelection() {
    state = state.copyWith(isFullscreen: true);
  }

  void openDestinationSelection() {
    _invalidateFareEstimate();
    state = state.copyWith(selectingDestination: true);
    final dest = _ref.read(lesrideLocationProvider).destinationLocation;
    if (dest != null) {
      _ref.read(lesrideLocationProvider.notifier).setSelectedLocation(dest);
      focusOn(dest);
    }
    openMapSelection();
  }

  void openPickupSelection() {
    _invalidateFareEstimate();
    state = state.copyWith(selectingDestination: false);
    final pickup = _ref.read(lesrideLocationProvider).pickupLocation;
    if (pickup != null) {
      _ref.read(lesrideLocationProvider.notifier).setSelectedLocation(pickup);
      focusOn(pickup);
    }
    openMapSelection();
  }

  /// Moves the endpoint being edited to the pin, if it is not there already.
  /// An endpoint already at the pin keeps its address: looking it up again
  /// would erase the details the customer just confirmed.
  Future<void> applyPin() async {
    final location = _ref.read(lesrideLocationProvider);
    final pin = location.selectedLocation;
    final endpoint = state.selectingDestination
        ? location.destinationLocation
        : location.pickupLocation;
    if (pin == null || pin == endpoint) return;
    final notifier = _ref.read(lesrideLocationProvider.notifier);
    await (state.selectingDestination
        ? notifier.updateDestination(pin)
        : notifier.updatePickup(pin));
  }

  Future<void> confirmSelection() async {
    print(
      '🔵 LesRide: confirmSelection() called - this is the ONLY place routes should be calculated',
    );

    await applyPin();
    final locationState = _ref.read(lesrideLocationProvider);

    state = state.copyWith(
      isFullscreen: false,
      shouldCollapseAfterFullscreen: true,
      pendingFit: true,
    );

    print(
      '🔵 LesRide: confirmSelection - pickup: ${locationState.pickupLocation}, destination: ${locationState.destinationLocation}',
    );

    if (locationState.pickupLocation != null &&
        locationState.destinationLocation != null) {
      print('🔵 LesRide: Calling fetchRouteIfBothSet - MANUAL CONFIRMATION');
      await _ref
          .read(lesrideLocationProvider.notifier)
          .fetchRouteIfBothSet(forceAllow: true);
      await fetchFareEstimate();

      // Debug: Check if route was created
      final updatedState = _ref.read(lesrideLocationProvider);
      print(
        '🔵 LesRide: After route fetch - polylines: ${updatedState.routePolylines.length}',
      );
    } else {
      print('🔵 LesRide: Missing locations for route calculation');
    }

    WidgetsBinding.instance.addPostFrameCallback((_) => fitBoundsOrSelected());
  }

  Future<void> focusOn(LatLng? target) async {
    if (target == null) return;
    final controller = _mainMapController;
    await Future.wait([
      if (controller != null)
        controller.animateCamera(CameraUpdate.newLatLng(target)),
    ]);
  }

  void updatePaymentMethod(String method) {
    state = state.copyWith(paymentMethod: method);
  }

  Future<void> selectVehicle(LesrideVehicleOption vehicle) async {
    if (!vehicle.isAvailable || vehicle == state.selectedVehicle) return;

    _fareRequestId++;
    state = state.copyWith(
      selectedVehicle: vehicle,
      clearFareEstimate: true,
      clearFareError: true,
    );
    await fetchFareEstimate();
  }

  Future<bool> fetchFareEstimate() async {
    final requestId = ++_fareRequestId;
    final locationState = _ref.read(lesrideLocationProvider);
    final pickup = locationState.pickupLocation;
    final dropoff = locationState.destinationLocation;
    final distanceKm = locationState.distanceInKm;
    final selectedVehicle = state.selectedVehicle;

    if (pickup == null || dropoff == null || distanceKm == null) {
      state = state.copyWith(
        clearFareEstimate: true,
        isLoadingFare: false,
        fareError: 'Confirm your pickup and destination to calculate the fare.',
      );
      return false;
    }

    if (distanceKm <= 0) {
      state = state.copyWith(
        clearFareEstimate: true,
        isLoadingFare: false,
        fareError: 'Pickup and destination must be different.',
      );
      return false;
    }

    state = state.copyWith(
      isLoadingFare: true,
      clearFareEstimate: true,
      clearFareError: true,
    );

    FareBreakdownResult? result;
    var failure = 'Unable to calculate the fare. Please try again.';
    try {
      result = await getIt<OrderRemoteDataSource>().getFareBreakdownFull(
        serviceId: BookingServiceIds.lesride,
        estimatedDistanceM: (distanceKm * 1000).round(),
        pickupLat: pickup.latitude,
        pickupLng: pickup.longitude,
        dropoffLat: dropoff.latitude,
        dropoffLng: dropoff.longitude,
        vehicleType: selectedVehicle.code,
      );
    } catch (e) {
      failure = ApiErrorMapper.message(e, fallbackEn: failure);
    }

    if (!_isCurrentFareRequest(
      requestId,
      pickup,
      dropoff,
      distanceKm,
      selectedVehicle,
    )) {
      return false;
    }

    if (result == null ||
        !result.baseFare.isFinite ||
        !result.total.isFinite ||
        !result.distanceKm.isFinite ||
        result.baseFare <= 0 ||
        result.total < result.baseFare ||
        result.distanceKm <= 0) {
      state = state.copyWith(
        isLoadingFare: false,
        fareError: failure,
      );
      return false;
    }

    state = state.copyWith(
      fareEstimate: result,
      isLoadingFare: false,
      clearFareError: true,
    );
    return true;
  }

  void _invalidateFareEstimate() {
    _fareRequestId++;
    state = state.copyWith(
      clearFareEstimate: true,
      isLoadingFare: false,
      clearFareError: true,
    );
  }

  bool _isCurrentFareRequest(
    int requestId,
    LatLng pickup,
    LatLng dropoff,
    double distanceKm,
    LesrideVehicleOption vehicle,
  ) {
    final currentLocation = _ref.read(lesrideLocationProvider);
    return requestId == _fareRequestId &&
        currentLocation.pickupLocation == pickup &&
        currentLocation.destinationLocation == dropoff &&
        currentLocation.distanceInKm == distanceKm &&
        state.selectedVehicle == vehicle;
  }

  void setPendingFit(bool value) {
    state = state.copyWith(pendingFit: value);
  }

  void setShouldCollapseAfterFullscreen(bool value) {
    state = state.copyWith(shouldCollapseAfterFullscreen: value);
  }

  // Handle route auto-fetching when locations change
  void handleLocationChange(
    LesrideLocationState? previous,
    LesrideLocationState next,
  ) {
    updateCamera(next);

    if (previous != null &&
        (previous.pickupLocation != next.pickupLocation ||
            previous.destinationLocation != next.destinationLocation ||
            previous.distanceInKm != next.distanceInKm)) {
      _invalidateFareEstimate();
    }

    // DON'T auto-fetch route on location change
    // Route will be fetched only when user confirms location via confirmSelection()
  }

  // Handle post-frame callbacks for pending operations
  void handlePostFrameCallbacks() {
    if (state.pendingFit) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        setPendingFit(false);
        fitBoundsOrSelected();
      });
    }
  }

  // Handle booking action with validation and dialog
  Future<void> handleBook(BuildContext context) async {
    if (!await NetworkGuard.ensureOnline(context)) return;
    if (!context.mounted) return;

    final locationState = _ref.read(lesrideLocationProvider);

    // Check if destination is set
    if (locationState.destinationLocation == null ||
        locationState.destinationAddress == null) {
      // Show warning message if destination is not set
      SnackBarUtils.showWarning(
        context,
        'Please select a destination before booking',
      );
      return;
    }

    if (locationState.pickupLocation == null ||
        locationState.distanceInKm == null ||
        locationState.distanceInKm! <= 0) {
      SnackBarUtils.showWarning(
        context,
        'Please confirm your pickup and destination first',
      );
      return;
    }

    // Refresh immediately before confirmation so a rate/location change cannot
    // leave an old quote in the booking dialog.
    if (!await fetchFareEstimate()) {
      if (context.mounted) {
        SnackBarUtils.showWarning(
          context,
          state.fareError ?? 'Unable to calculate the fare. Please try again.',
        );
      }
      return;
    }
    if (!context.mounted) return;

    // Show booking summary dialog with blurred background
    final confirmed = await showDialog<bool>(
      context: context,
      barrierColor: Colors.transparent,
      builder: (context) => const LesrideBookingDialogWrapper(),
    );

    if (confirmed == true) {
      if (context.mounted) {
        // Double-tap guard
        if (state.isBooking) return;
        state = state.copyWith(isBooking: true);

        if (!await NetworkGuard.ensureOnline(context)) {
          state = state.copyWith(isBooking: false);
          return;
        }
        if (!context.mounted) {
          state = state.copyWith(isBooking: false);
          return;
        }
        if (!await ActiveOrderLimitGuard.ensureCanBook(context)) {
          state = state.copyWith(isBooking: false);
          return;
        }
        if (!context.mounted) {
          state = state.copyWith(isBooking: false);
          return;
        }
        try {
          final orderDataSource = getIt<OrderRemoteDataSource>();
          final locationState = _ref.read(lesrideLocationProvider);
          final profileState = _ref.read(profileProvider);
          final user = profileState.user;
          final selectedVehicle = state.selectedVehicle;
          final quotedFare = state.fareEstimate;

          if (!selectedVehicle.isAvailable || quotedFare == null) {
            SnackBarUtils.showWarning(
              context,
              'Please select an available vehicle and calculate the fare again.',
            );
            return;
          }

          final pickup = locationState.pickupLocation!;
          final dropoff = locationState.destinationLocation!;

          final serviceArea = await ServiceAreaChecker.checkBookingPoints(
            pickupLat: pickup.latitude,
            pickupLng: pickup.longitude,
            dropoffLat: dropoff.latitude,
            dropoffLng: dropoff.longitude,
          );
          if (!context.mounted) return;
          if (!serviceArea.isAvailable) {
            SnackBarUtils.showWarning(
              context,
              '${serviceArea.messageEn}\n${serviceArea.messageTl}',
            );
            return;
          }

          final createOrderRequest = CreateOrderRequestDto(
            serviceId: BookingServiceIds.lesride,
            estimatedDistanceM: (locationState.distanceInKm! * 1000).round(),
            pickup: OrderAddressDto(
              address:
                  locationState.pickupAddress?.riderText ?? 'Pickup Location',
              lat: pickup.latitude,
              lng: pickup.longitude,
              contactName: user?.name ?? 'Customer',
              contactPhone: user?.phone ?? '+639123456789',
            ),
            dropoff: OrderAddressDto(
              address:
                  locationState.destinationAddress?.riderText ?? 'Destination',
              lat: dropoff.latitude,
              lng: dropoff.longitude,
              contactName: user?.name ?? 'Customer',
              contactPhone: user?.phone ?? '+639123456789',
            ),
            notes: 'LesRide booking',
            paymentMethod: state.paymentMethod,
            vehicleType: selectedVehicle.code,
            passengerName: user?.name ?? 'Customer',
            meta: {
              'vehicle_type': selectedVehicle.code,
              'passenger_name': user?.name ?? 'Customer',
              'distance_km': locationState.distanceInKm,
              'duration_seconds': locationState.durationInSeconds,
              'order_type': 'lesride',
            },
          );

          // ── Debug: full booking payload before API call ──────────
          debugPrint('── LesRide Booking Debug ──');
          debugPrint('  vehicle display name : ${selectedVehicle.label}');
          debugPrint('  vehicle code (ID)    : ${selectedVehicle.code}');
          debugPrint('  vehicle_type value   : ${createOrderRequest.vehicleType}');
          debugPrint('  payment_method       : ${createOrderRequest.paymentMethod}');
          debugPrint('  service_id           : ${createOrderRequest.serviceId}');
          debugPrint('  estimated_distance_m : ${createOrderRequest.estimatedDistanceM}');
          debugPrint('  meta vehicle_type    : ${createOrderRequest.meta?['vehicle_type']}');
          debugPrint('  full payload         : ${createOrderRequest.toJson()}');
          // ─────────────────────────────────────────────────────────

          if (!await ensurePaymentMethodAllowed(
            _ref,
            paymentMethod: state.paymentMethod,
            context: context,
          )) {
            return;
          }
          if (!context.mounted) return;

          final walletOk = await validateWalletBalanceForOrder(
            _ref,
            amount: quotedFare.total,
            paymentMethod: state.paymentMethod,
            context: context,
          );
          if (!walletOk) return;
          if (!context.mounted) return;

          final response = await orderDataSource.createOrder(
            createOrderRequest,
          );
          print(
            '🟢 LesRide: Order created successfully - ID: ${response.data.id}',
          );

          final payAmount = response.data.effectiveTotalAmount > 0
              ? response.data.effectiveTotalAmount
              : response.data.estimatedFare;

          if (!context.mounted) return;

          final paid = await completeBookingPayment(
            context: context,
            ref: _ref,
            orderId: response.data.id,
            amount: payAmount,
            paymentMethod: state.paymentMethod,
            serviceLabel: 'LesRide',
          );
          if (!paid) return;
          if (!context.mounted) return;

          final orderId = response.data.id.toString();

          AppRouter.pushReplacement(
            context,
            BookingRoutes.driverFinding,
            arguments: {
              'orderId': orderId,
              'orderType': 'LesRide',
              'orderData': {
                'pickup': locationState.pickupLocation?.toString(),
                'destination': locationState.destinationLocation?.toString(),
                'paymentMethod': state.paymentMethod,
                'fare': payAmount,
              },
            },
          );
        } catch (e) {
          print('🔴 LesRide: Error creating order - $e');
          if (context.mounted) {
            SnackBarUtils.showErrorFrom(
              context,
              e,
              fallbackEn: 'Could not create your LesRide booking.',
              fallbackTl: 'Hindi makagawa ng LesRide booking.',
            );
          }
        } finally {
          state = state.copyWith(isBooking: false);
        }
      }
    }
  }

  // Collapse sheet helper
  void collapseSheet(DraggableScrollableController controller) {
    if (!controller.isAttached) return;
    controller.animateTo(
      sheetMin,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }
}

final lesrideProvider = StateNotifierProvider<LesrideNotifier, LesrideState>((
  ref,
) {
  return LesrideNotifier(ref);
});
