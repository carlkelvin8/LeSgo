import 'package:lesgo/core/theme/app_colors.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../provider/main/booking/lesgo_location_provider.dart';
import '../../../provider/main/booking/lesgo_provider.dart';
import '../../../../core/utils/responsive_utils.dart';
import '../../../../core/utils/voucher_service_utils.dart';
import '../../../../core/utils/ph_address.dart';
import '../../location/address_details_sheet.dart';
import '../../widgets.dart';
import '../leseat/checkout/voucher_bottom_sheet.dart';

class LesgoMainContent extends ConsumerWidget {
  final DraggableScrollableController sheetController;
  final Function(GoogleMapController) onMainMapCreated;
  final Function(GoogleMapController) onOverlayMapCreated;
  final VoidCallback onCollapseSheet;
  final TextEditingController itemLocationController;
  final TextEditingController itemWeightController;
  final ValueChanged<String>? onItemLocationChanged;
  final ValueChanged<String>? onItemWeightChanged;
  final TextEditingController? pickupNotesController;
  final TextEditingController? dropoffNotesController;

  const LesgoMainContent({
    super.key,
    required this.sheetController,
    required this.onMainMapCreated,
    required this.onOverlayMapCreated,
    required this.onCollapseSheet,
    required this.itemLocationController,
    required this.itemWeightController,
    this.onItemLocationChanged,
    this.onItemWeightChanged,
    this.pickupNotesController,
    this.dropoffNotesController,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isFullscreen = ref.watch(lesgoProvider.select((s) => s.isFullscreen));
    final shouldCollapse = ref.watch(
      lesgoProvider.select((s) => s.shouldCollapseAfterFullscreen),
    );
    final paymentMethod = ref.watch(
      lesgoProvider.select((s) => s.paymentMethod),
    );
    // Book is disabled (spinner) while booking, or while the route/fare is
    // still being calculated.
    final isBooking = ref.watch(
      lesgoProvider.select((s) => s.isBooking || s.isLoadingFare),
    );
    final isRouteLoading = ref.watch(
      lesgoLocationProvider.select((s) => s.isLoadingRoute),
    );
    final voucherCode = ref.watch(lesgoProvider.select((s) => s.voucherCode));
    final canApplyVoucher = ref.watch(
      lesgoLocationProvider.select(
        (s) => s.pickupLocation != null && s.destinationLocation != null,
      ),
    );
    final selectingDestination = ref.watch(
      lesgoProvider.select((s) => s.selectingDestination),
    );
    final pickupAddress = ref.watch(
      lesgoLocationProvider.select((s) => s.pickupAddress),
    );
    final notifier = ref.read(lesgoProvider.notifier);

    Future<void> showVoucherPicker(BuildContext context) async {
      final code = await showVoucherBottomSheet(
        context,
        serviceId: BookingServiceIds.lesgo,
        title: 'LesGo Vouchers',
      );
      if (code == null || !context.mounted) return;

      final error = await notifier.applyVoucher(code);
      if (!context.mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error ?? 'LesGo voucher applied'),
          backgroundColor: error != null ? Colors.red : Colors.green,
        ),
      );
    }

    // Handle post-frame callbacks
    if (shouldCollapse && !isFullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        notifier.setShouldCollapseAfterFullscreen(false);
        onCollapseSheet();
      });
    }
    notifier.handlePostFrameCallbacks();

    final mapHeight = ResponsiveUtils.screenHeight(context) * 0.5;
    final sheetMax = notifier.sheetMax;
    final sheetMin = notifier.sheetMin;
    final sheetDefault = notifier.sheetDefault;

    return Stack(
      children: [
        if (!isFullscreen)
          Positioned.fill(
            child: LesgoMapPanel(
              height: mapHeight,
              onMapCreated: onMainMapCreated,
              onUseCurrentLocation: () => notifier.useCurrentLocation(),
              onToggleFullscreen: () => notifier.toggleFullscreen(),
              onMapTap: (latLng) => notifier.onMapTap(latLng),
            ),
          ),
        if (!isFullscreen)
          DraggableScrollableSheet(
            controller: sheetController,
            initialChildSize: sheetDefault,
            minChildSize: sheetMin,
            maxChildSize: sheetMax,
            snap: true,
            snapAnimationDuration: const Duration(milliseconds: 200),
            builder: (context, scrollController) {
              return LesgoDetailsPanel(
                locationState: ref.read(lesgoLocationProvider),
                onChangeCurrent: () => notifier.openPickupSelection(),
                onChangeDestination: () => notifier.openDestinationSelection(),
                paymentMethod: paymentMethod,
                isBooking: isBooking || isRouteLoading,
                onPaymentChanged: (val) {
                  if (val != null) {
                    notifier.updatePaymentMethod(val);
                  }
                },
                onBook: () => notifier.handleBook(context),
                appliedVoucher: voucherCode,
                voucherEnabled: canApplyVoucher,
                onApplyVoucher: () => showVoucherPicker(context),
                onRemoveVoucher: () => notifier.removeVoucher(),
                itemLocationController: itemLocationController,
                itemWeightController: itemWeightController,
                onItemLocationChanged: onItemLocationChanged,
                onItemWeightChanged: onItemWeightChanged,
                pickupNotesController: pickupNotesController,
                dropoffNotesController: dropoffNotesController,
                scrollController: scrollController,
              );
            },
          ),
        if (isFullscreen)
          Stack(
            children: [
              FullscreenMapOverlay(
                onMapCreated: onOverlayMapCreated,
                onUseCurrentLocation: () => notifier.useCurrentLocation(),
                onToggleFullscreen: () => notifier.toggleFullscreen(),
                onMapTap: (latLng) => notifier.onMapTap(latLng),
                mapWidget: LesgoMapWidget(
                  onMapCreated: onOverlayMapCreated,
                  onUseCurrentLocation: () => notifier.useCurrentLocation(),
                  onToggleFullscreen: () => notifier.toggleFullscreen(),
                  onMapTap: (latLng) => notifier.onMapTap(latLng),
                  onMarkerDragEnd: (latLng) => notifier.onMapTap(latLng),
                  isFullscreen: true,
                ),
                shouldShow: () => true,
                showZoomControls: false,
                showLocationButton: false,
                customTopRightControls: Material(
                  color: AppColors.surface(context, Colors.white),
                  elevation: 4,
                  borderRadius: BorderRadius.circular(8),
                  child: InkWell(
                    onTap: () => notifier.toggleFullscreen(),
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 40,
                      height: 40,
                      child: Icon(
                        Icons.close,
                        color: AppColors.accent(
                          context,
                          const Color(0xFF5F2D82),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              if (ref.watch(lesgoLocationProvider.select((s) => s.isLoading)) &&
                  pickupAddress == null)
                Positioned.fill(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 5.0, sigmaY: 5.0),
                    child: Container(
                      color: Colors.white.withValues(alpha: 0.1),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: ResponsiveUtils.fontSize(context, 80),
                              height: ResponsiveUtils.fontSize(context, 80),
                              decoration: BoxDecoration(
                                color: AppColors.surface(context, Colors.white),
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.1),
                                    blurRadius: 10,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              child: Center(
                                child: MapLoadingIndicator(
                                  size: ResponsiveUtils.fontSize(context, 48),
                                ),
                              ),
                            ),
                            SizedBox(
                              height: ResponsiveUtils.spacing(context, 16),
                            ),
                            const LoadingTextWithDots(),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        if (isFullscreen)
          Positioned(
            top: ResponsiveUtils.spacing(context, 16),
            left: 0,
            right: 0,
            child: MapSearchBar(
              requirePreviewConfirmation: true,
              isSelectingDestination: selectingDestination,
              onPlaceSelected:
                  (latLng, formattedAddress, addressComponents) async {
                    final locationNotifier = ref.read(
                      lesgoLocationProvider.notifier,
                    );
                    if (selectingDestination) {
                      await locationNotifier.updateDestinationWithAddress(
                        latLng,
                        formattedAddress,
                        addressComponents,
                      );
                    } else {
                      await locationNotifier.updatePickupWithAddress(
                        latLng,
                        formattedAddress,
                        addressComponents,
                      );
                    }
                  },
              onAnimateToLocation: (latLng) =>
                  notifier.animateOverlayToLocation(latLng),
            ),
          ),
        if (isFullscreen)
          Positioned(
            left: 16,
            right: 16,
            bottom: 32,
            child: PrimaryButton(
              text: 'Confirm location',
              onPressed: () async {
                // Pinned spots are often only city-level, so ask the customer
                // to confirm and complete the exact address first.
                await notifier.applyPin();
                if (!context.mounted) return;
                final loc = ref.read(lesgoLocationProvider);
                final current = selectingDestination
                    ? loc.destinationAddress
                    : loc.pickupAddress;
                final result = await AddressDetailsSheet.show(
                  context,
                  initial: current?.asPh ?? const PhAddress(),
                  title: selectingDestination
                      ? 'Confirm drop-off address'
                      : 'Confirm pick-up address',
                );
                if (result == null || !context.mounted) return;
                ref
                    .read(lesgoLocationProvider.notifier)
                    .setAddressDetails(
                      destination: selectingDestination,
                      details: result,
                    );
                await notifier.confirmSelection();
              },
            ),
          ),
      ],
    );
  }
}
