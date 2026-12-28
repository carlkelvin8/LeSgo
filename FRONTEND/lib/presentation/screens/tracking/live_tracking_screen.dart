import '../../../core/utils/order_status_mapper.dart';
import '../../../core/utils/snackbar_utils.dart';
import 'package:lesgo/core/theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../provider/tracking/live_tracking_provider.dart';
import '../../widgets/tracking/order_status_timeline.dart';
import '../../widgets/tracking/driver_info_card.dart';
import '../../widgets/orders/cancel_order_dialog.dart';
import '../chat/chat_screen.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import '../../../core/constants/map_styles.dart';
import '../../../core/utils/order_cancel_utils.dart';
import '../../../data/data_source/order_remote_datasource.dart';
import '../../../core/di/injection.dart';
import '../../widgets/review/rate_order_card.dart';

class LiveTrackingScreen extends ConsumerStatefulWidget {
  final int orderId;

  const LiveTrackingScreen({Key? key, required this.orderId}) : super(key: key);

  @override
  ConsumerState<LiveTrackingScreen> createState() => _LiveTrackingScreenState();
}

class _LiveTrackingScreenState extends ConsumerState<LiveTrackingScreen> {
  GoogleMapController? _mapController;
  bool _isBottomSheetExpanded = false;
  bool _mapReady = false;
  bool _isCancelling = false;
  // The map is created before the tracking data arrives, so the first fit is
  // retried once the markers exist.
  bool _didInitialFit = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _fitBounds();
    });
  }

  @override
  void dispose() {
    try {
      _mapController?.dispose();
    } catch (_) {}
    _mapController = null;
    super.dispose();
  }

  void _fitBounds() {
    if (!_mapReady || _mapController == null) return;
    final bounds = ref
        .read(liveTrackingProvider(widget.orderId).notifier)
        .getCameraBounds();
    if (bounds != null) {
      _didInitialFit = true;
      try {
        _mapController!.animateCamera(
          CameraUpdate.newLatLngBounds(bounds, 100),
        );
      } catch (_) {}
    }
  }

  void _callDriver() {
    final driverInfo = ref
        .read(liveTrackingProvider(widget.orderId))
        .driverInfo;
    if (driverInfo?.phone != null) {
      launchUrl(Uri.parse('tel:${driverInfo!.phone}'));
    }
  }

  void _openChat() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatScreen(orderId: widget.orderId)),
    );
  }

  Future<void> _handleCancelOrder() async {
    final result = await showDialog<String>(
      context: context,
      builder: (context) => const CancelOrderDialog(),
    );

    if (result != null && mounted) {
      setState(() => _isCancelling = true);

      try {
        final dataSource = getIt<OrderRemoteDataSource>();
        await dataSource.cancelOrder(widget.orderId, result);

        if (mounted) {
          setState(() => _isCancelling = false);
          SnackBarUtils.showSuccess(context, 'Order cancelled successfully');
          Navigator.pop(context);
        }
      } catch (e) {
        if (mounted) {
          setState(() => _isCancelling = false);
          SnackBarUtils.showErrorFrom(
            context,
            e,
            fallbackEn: 'Could not cancel order.',
            fallbackTl: 'Hindi makansela ang order.',
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final trackingState = ref.watch(liveTrackingProvider(widget.orderId));

    ref.listen<LiveTrackingState>(liveTrackingProvider(widget.orderId), (
      previous,
      next,
    ) {
      if (!_didInitialFit && next.markers.isNotEmpty) {
        // Wait for the markers to be applied to the map before fitting.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _fitBounds();
        });
      }
      if (!next.followDriver) return;
      final target = next.displayedDriverLocation ?? next.driverLocation;
      if (previous?.displayedDriverLocation != next.displayedDriverLocation &&
          target != null &&
          _mapController != null &&
          _mapReady) {
        _mapController!.animateCamera(
          CameraUpdate.newCameraPosition(
            CameraPosition(
              target: target,
              zoom: 16.5,
              bearing: next.driverHeading ?? 0.0,
              tilt: 45.0,
            ),
          ),
        );
      }
    });

    return Scaffold(
      body: Stack(
        children: [
          // Map
          GoogleMap(
            initialCameraPosition: const CameraPosition(
              target: LatLng(12.8797, 121.7740),
              zoom: 6,
            ),
            style: MapStyles.dark,
            markers: trackingState.markers,
            polylines: trackingState.polylines,
            myLocationEnabled: true,
            myLocationButtonEnabled: false,
            zoomControlsEnabled: false,
            mapToolbarEnabled: false,
            onMapCreated: (controller) {
              if (mounted) {
                _mapController = controller;
                _mapReady = true;
                _fitBounds();
              }
            },
          ),

          // Loading overlay
          if (trackingState.isLoading)
            Container(
              color: AppColors.surface(
                context,
                Colors.black,
              ).withValues(alpha: 0.3),
              child: const Center(child: CircularProgressIndicator()),
            ),

          // Top bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Container(
                padding: const EdgeInsets.all(16),
                child: Row(
                  children: [
                    // Back button
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.surface(context, Colors.white),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.1),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.arrow_back),
                        onPressed: () => Navigator.pop(context),
                      ),
                    ),
                    const SizedBox(width: 16),

                    // Order ID
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surface(context, Colors.white),
                          borderRadius: BorderRadius.circular(12),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.1),
                              blurRadius: 8,
                            ),
                          ],
                        ),
                        child: Text(
                          'Track your order',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 16),

                    // Refresh button
                    Container(
                      decoration: BoxDecoration(
                        color: AppColors.surface(context, Colors.white),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.1),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: IconButton(
                        icon: const Icon(Icons.refresh),
                        onPressed: () {
                          ref
                              .read(
                                liveTrackingProvider(widget.orderId).notifier,
                              )
                              .refreshTracking();
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          if (trackingState.error != null)
            Positioned(
              top: 100,
              left: 16,
              right: 16,
              child: Material(
                color: Colors.red.shade700,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    trackingState.error!,
                    style: const TextStyle(color: Colors.white, fontSize: 13),
                  ),
                ),
              ),
            ),

          Positioned(
            right: 16,
            bottom:
                (_isBottomSheetExpanded
                    ? (MediaQuery.sizeOf(context).height * 0.8).clamp(440, 640)
                    : (MediaQuery.sizeOf(context).height * 0.28).clamp(
                        160,
                        280,
                      )) +
                8,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _mapFab(
                  icon: trackingState.followDriver
                      ? Icons.gps_fixed
                      : Icons.gps_not_fixed,
                  tooltip: trackingState.followDriver
                      ? 'Following driver'
                      : 'Follow driver off',
                  onPressed: () => ref
                      .read(liveTrackingProvider(widget.orderId).notifier)
                      .toggleFollowDriver(),
                  isActive: trackingState.followDriver,
                ),
                const SizedBox(height: 8),
                _mapFab(
                  icon: Icons.share_location,
                  tooltip: 'Share location',
                  onPressed: () {
                    final text = ref
                        .read(liveTrackingProvider(widget.orderId).notifier)
                        .buildShareLocationText();
                    Share.share(text);
                  },
                ),
                const SizedBox(height: 8),
                _mapFab(
                  icon: Icons.my_location,
                  tooltip: 'Fit route',
                  onPressed: _fitBounds,
                ),
              ],
            ),
          ),

          // Bottom sheet
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              height: _isBottomSheetExpanded
                  ? (MediaQuery.sizeOf(context).height * 0.8).clamp(440, 640)
                  : (MediaQuery.sizeOf(context).height * 0.28).clamp(160, 280),
              decoration: BoxDecoration(
                color: AppColors.surface(context, Colors.white),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.1),
                    blurRadius: 10,
                    offset: const Offset(0, -5),
                  ),
                ],
              ),
              child: Column(
                children: [
                  // Drag handle
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(
                      () => _isBottomSheetExpanded = !_isBottomSheetExpanded,
                    ),
                    onVerticalDragUpdate: (details) {
                      final delta = details.primaryDelta ?? 0;
                      if (delta < -5) {
                        setState(() => _isBottomSheetExpanded = true);
                      } else if (delta > 5) {
                        setState(() => _isBottomSheetExpanded = false);
                      }
                    },
                    child: SizedBox(
                      width: double.infinity,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Container(
                          margin: const EdgeInsets.only(top: 4),
                          width: 40,
                          height: 4,
                          decoration: BoxDecoration(
                            color: AppColors.surface(
                              context,
                              Colors.grey[300]!,
                            ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ),

                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // ETA Section
                          if (trackingState.showsEta)
                            _buildEtaSection(trackingState),
                          if (trackingState.orderStatus == 'completed')
                            RateOrderCard(orderId: widget.orderId),

                          const SizedBox(height: 20),

                          // Order Status
                          _buildStatusSection(trackingState),

                          const SizedBox(height: 20),

                          // Driver Info
                          if (trackingState.driverInfo != null)
                            DriverInfoCard(
                              driverInfo: trackingState.driverInfo!,
                              onCall: _callDriver,
                              onChat: _openChat,
                            ),

                          // Cancel button (only if order can be cancelled)
                          if (canCustomerCancelOrderStatus(
                            trackingState.orderStatus,
                          )) ...[
                            const SizedBox(height: 16),
                            SizedBox(
                              width: double.infinity,
                              child: OutlinedButton(
                                onPressed: _isCancelling
                                    ? null
                                    : _handleCancelOrder,
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: Colors.red[700],
                                  side: BorderSide(color: Colors.red[700]!),
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 14,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                child: _isCancelling
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : const Text(
                                        'Cancel Order',
                                        style: TextStyle(
                                          fontFamily: 'TT Fors',
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                              ),
                            ),
                          ],

                          if (_isBottomSheetExpanded) ...[
                            const SizedBox(height: 20),
                            const Divider(),
                            const SizedBox(height: 20),

                            // Order Timeline
                            if (trackingState.tracking != null)
                              OrderStatusTimeline(
                                tracking: trackingState.tracking!,
                              ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEtaSection(LiveTrackingState state) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Colors.blue.shade400, Colors.blue.shade600],
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.2),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.access_time, color: Colors.white, size: 32),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Estimated Arrival',
                  style: TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  state.eta!,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (state.distance != null)
                  Text(
                    state.distance!,
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
              ],
            ),
          ),
          if (state.isLoadingRoute)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildStatusSection(LiveTrackingState state) {
    final statusColor = _getStatusColor(state.orderStatus);
    final statusText = _getStatusText(state.orderStatus);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: statusColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: statusColor.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(_getStatusIcon(state.orderStatus), color: statusColor, size: 24),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Order Status',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.foreground(context, Colors.grey),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  statusText,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: statusColor,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'pending':
        return Colors.orange;
      case 'accepted':
      case 'picked_up':
      case 'in_transit':
        return Colors.blue;
      case 'completed':
        return Colors.green;
      case 'cancelled':
      case 'failed':
        return Colors.red;
      default:
        return Colors.grey;
    }
  }

  String _getStatusText(String status) {
    switch (status.toLowerCase()) {
      case 'pending':
        return 'Finding Driver...';
      case 'accepted':
        return 'Driver Accepted';
      case 'picked_up':
        return 'Order Picked Up';
      case 'in_transit':
        return 'On The Way';
      case 'completed':
        return 'Delivered';
      case 'cancelled':
        return 'Cancelled';
      case 'failed':
        return 'Failed';
      default:
        // Never show a raw enum such as READY_FOR_PICKUP.
        return OrderStatusMapper.toDisplayLabel(status);
    }
  }

  IconData _getStatusIcon(String status) {
    switch (status.toLowerCase()) {
      case 'pending':
        return Icons.hourglass_empty;
      case 'accepted':
        return Icons.check_circle;
      case 'picked_up':
        return Icons.shopping_bag;
      case 'in_transit':
        return Icons.local_shipping;
      case 'completed':
        return Icons.done_all;
      case 'cancelled':
      case 'failed':
        return Icons.cancel;
      default:
        return Icons.info;
    }
  }

  Widget _mapFab({
    required IconData icon,
    required VoidCallback onPressed,
    String? tooltip,
    bool isActive = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: isActive
            ? AppColors.accent(context, Color(0xFF5F2D82))
            : AppColors.surface(context, Colors.white),
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(color: Colors.black.withValues(alpha: 0.1), blurRadius: 8),
        ],
      ),
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(
          icon,
          color: isActive
              ? Colors.white
              : AppColors.foreground(context, Colors.black87),
        ),
        onPressed: onPressed,
      ),
    );
  }
}
