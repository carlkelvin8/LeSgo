import '../../../../../core/utils/map_pins.dart';
import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../../../provider/main/riderside/rider_orders_provider.dart';
import '../../../../provider/main/riderside/rider_duty_provider.dart';
import '../../../../provider/main/riderside/rider_location_provider.dart';
import '../../../../widgets/main/riderside/map/map_zoom_controls.dart';
import '../../../../../core/config/secrets_config.dart';
import '../../../../../core/services/api_service.dart';
import '../../../../../core/utils/location_permission_utils.dart';
import '../../../../../core/utils/app_logger.dart';
import '../../../../../core/utils/responsive_utils.dart';
import '../../../../../core/utils/rider_route_utils.dart';
import '../../../../../core/utils/rider_navigation_launcher.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/dark_aware_colors.dart';

// Custom painter for map pattern
class MapPatternPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.grey.withValues(alpha: 0.2)
      ..strokeWidth = 1;

    // Draw grid pattern
    for (double i = 0; i < size.width; i += 20) {
      canvas.drawLine(Offset(i, 0), Offset(i, size.height), paint);
    }
    for (double i = 0; i < size.height; i += 20) {
      canvas.drawLine(Offset(0, i), Offset(size.width, i), paint);
    }
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

// Custom painter for route line
class RoutePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.blue
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke;

    final path = Path();
    path.moveTo(size.width * 0.2, 170);
    path.quadraticBezierTo(
      size.width * 0.4, 150,
      size.width * 0.4, 220,
    );
    path.quadraticBezierTo(
      size.width * 0.6, 280,
      size.width * 0.8, 320,
    );

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(CustomPainter oldDelegate) => false;
}

class RiderMapScreen extends ConsumerStatefulWidget {
  final int? orderId; // Optional: if viewing a specific order

  const RiderMapScreen({
    super.key,
    this.orderId,
  });

  @override
  ConsumerState<RiderMapScreen> createState() => _RiderMapScreenState();
}

class _RiderMapScreenState extends ConsumerState<RiderMapScreen> {
  GoogleMapController? _mapController;
  bool _mapReady = false;
  Position? _currentPosition;
  Set<Marker> _markers = {};
  Set<Polyline> _polylines = {};
  final Completer<GoogleMapController> _controller = Completer();
  bool _isLoadingRoute = false;

  @override
  void initState() {
    super.initState();
    AppLogger.debug('🗺️ RiderMapScreen initState called - FIXED ZOOM CONTROLS v2');
    _initializeMap();
  }

  @override
  void dispose() {
    AppLogger.debug('🗺️ RiderMapScreen dispose called');
    ref.read(riderLocationProvider.notifier).setActiveOrderId(null);
    
    // Properly dispose map controller
    if (_mapController != null) {
      _mapController!.dispose();
      _mapController = null;
    }
    
    // Complete the completer if not already done to prevent memory leaks
    if (!_controller.isCompleted) {
      try {
        _controller.completeError('Map disposed');
      } catch (_) {
        // Completer was already completed
      }
    }
    
    super.dispose();
  }

  Position _positionFromCoords(double lat, double lng) {
    return Position(
      latitude: lat,
      longitude: lng,
      timestamp: DateTime.now(),
      accuracy: 0,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }

  Future<void> _initializeMap() async {
    await _requestLocationPermission();
    if (!mounted) return;
    final notifier = ref.read(riderLocationProvider.notifier);
    notifier.setActiveOrderId(widget.orderId);
    if (!ref.read(riderLocationProvider).isTracking) {
      await notifier.startTracking(orderId: widget.orderId);
    }
    if (!mounted) return;
    final loc = ref.read(riderLocationProvider);
    if (loc.latitude != null && loc.longitude != null) {
      setState(() {
        _currentPosition = _positionFromCoords(loc.latitude!, loc.longitude!);
      });
      _updateMarkers();
    }
  }

  Future<void> _requestLocationPermission() async {
    final status = await Permission.locationWhenInUse.request();
    if (status.isGranted) {
      _getCurrentLocation();
    } else if (mounted) {
      await showLocationPermissionSnackBar(
        context,
        openSettings: permissionNeedsSettings(status),
      );
    }
  }

  Future<void> _getCurrentLocation() async {
    try {
      final position = await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.best,
      );
      if (mounted) {
        setState(() {
          _currentPosition = position;
        });
        _updateMarkers();
      }
    } catch (e) {
      AppLogger.error('Error getting location', e);
    }
  }

  /// Fetch live tracking data for the current order
  Future<void> _fetchLiveTrackingData() async {
    if (widget.orderId == null) return;
    
    try {
      final trackingData = await ApiService.getLiveOrderTracking(widget.orderId!);
      if (trackingData != null && mounted) {
        AppLogger.debug('📍 Live tracking data received: $trackingData');
        
        // Update markers with live driver location if available
        if (trackingData['driver_location'] != null) {
          final driverLoc = trackingData['driver_location'];
          final driverLat = driverLoc['latitude'] as double?;
          final driverLng = driverLoc['longitude'] as double?;
          
          if (driverLat != null && driverLng != null) {
            // Update current position with live driver location
            setState(() {
              _currentPosition = Position(
                latitude: driverLat,
                longitude: driverLng,
                timestamp: DateTime.now(),
                accuracy: 0,
                altitude: 0,
                altitudeAccuracy: 0,
                heading: 0,
                headingAccuracy: 0,
                speed: 0,
                speedAccuracy: 0,
              );
            });
            _updateMarkers();
            AppLogger.debug('🚗 Updated driver position from live tracking: $driverLat, $driverLng');
          }
        }
        
        // Update ETA if available
        if (trackingData['eta'] != null) {
          AppLogger.debug('⏱️ ETA: ${trackingData['eta']} minutes');
        }
      }
    } catch (e) {
      AppLogger.error('Error fetching live tracking data', e);
    }
  }

  void _updateMarkers() {
    final markers = <Marker>{};
    
    // Add current location marker
    if (_currentPosition != null) {
      markers.add(
        Marker(
          markerId: const MarkerId('current_location'),
          position: LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
          icon: MapPins.icon(MapPinKind.rider),
          anchor: MapPins.anchor,
          infoWindow: InfoWindow(title: AppLocalization.translate('your_location', ref.read(appLanguageProvider))),
        ),
      );
    }

    // Add order markers if viewing a specific order
    if (widget.orderId != null) {
      final ordersState = ref.read(riderOrdersProvider);
      final order = RiderRouteUtils.findOrder(ordersState, widget.orderId!);
      
      if (order != null) {
        // Add pickup marker (Green)
        markers.add(
          Marker(
            markerId: const MarkerId('pickup'),
            position: LatLng(order.pickupLat, order.pickupLng),
            icon: MapPins.icon(order.serviceId == 3 || order.serviceId == 4 ? MapPinKind.store : MapPinKind.customer),
          anchor: MapPins.anchor,
            infoWindow: InfoWindow(title: '${AppLocalization.translate('pickup', ref.read(appLanguageProvider))}: ${order.pickupDisplay}'),
          ),
        );
        
        // Add dropoff marker (Red)
        markers.add(
          Marker(
            markerId: const MarkerId('dropoff'),
            position: LatLng(order.dropoffLat, order.dropoffLng),
            icon: MapPins.icon(order.serviceId == 3 || order.serviceId == 4 ? MapPinKind.customer : MapPinKind.destination),
          anchor: MapPins.anchor,
            infoWindow: InfoWindow(
              title: order.serviceId == 3 || order.serviceId == 4
                  ? AppLocalization.translate('delivery_address', ref.read(appLanguageProvider))
                  : AppLocalization.translate('dropoff', ref.read(appLanguageProvider)),
              snippet: order.dropoffAddress,
            ),
          ),
        );

        // Fetch route if we have current location
        if (_currentPosition != null && !_isLoadingRoute) {
          _fetchRouteToOrder(order);
        }
      }
    }

    if (mounted) {
      setState(() {
        _markers = markers;
      });
    }
  }

  Future<void> _fetchRouteToOrder(RiderOrder order, {bool force = false}) async {
    if (_currentPosition == null || _isLoadingRoute) return;

    final target = RiderRouteUtils.navigationTarget(order);
    if (!force &&
        !RiderRouteUtils.needsRouteRefresh(
          riderLat: _currentPosition!.latitude,
          riderLng: _currentPosition!.longitude,
          destLat: target.destination.latitude,
          destLng: target.destination.longitude,
        )) {
      return;
    }

    if (mounted) {
      setState(() {
        _isLoadingRoute = true;
      });
    }

    try {
      AppLogger.debug('🗺️ Fetching route for order ${order.id}');

      final polylines = await RiderRouteUtils.buildNavigationPolylines(
        order: order,
        riderLat: _currentPosition!.latitude,
        riderLng: _currentPosition!.longitude,
        forceRefresh: force,
      );

      if (polylines.isEmpty) {
        AppLogger.warn('Order status ${order.status} - no route needed');
        if (mounted) {
          setState(() {
            _isLoadingRoute = false;
          });
        }
        return;
      }

      if (mounted) {
        setState(() {
          _polylines = polylines;
          _isLoadingRoute = false;
        });
        _fitBoundsToRoute();
      }

      AppLogger.debug('✅ Route created for order ${order.id}');
    } catch (e) {
      AppLogger.error('Error fetching route', e);
      if (mounted) {
        setState(() {
          _isLoadingRoute = false;
        });
      }
    }
  }

  Future<void> _fitBoundsToRoute() async {
    if (_markers.isEmpty) return;

    try {
      final GoogleMapController controller = await _controller.future;
      final bounds = _calculateBounds();
      await controller.animateCamera(
        CameraUpdate.newLatLngBounds(bounds, 100),
      );
    } catch (e) {
      AppLogger.error('Error fitting bounds', e);
    }
  }

  void _fitBounds() {
    if (!_mapReady || _mapController == null || _markers.isEmpty) return;
    
    try {
      final bounds = _calculateBounds();
      _mapController!.animateCamera(
        CameraUpdate.newLatLngBounds(bounds, 100),
      );
    } catch (_) {}
  }

  LatLngBounds _calculateBounds() {
    final positions = _markers.map((marker) => marker.position).toList();
    
    if (positions.isEmpty) {
      return LatLngBounds(
        southwest: const LatLng(12.8797, 121.7740),
        northeast: const LatLng(12.8797, 121.7740),
      );
    }
    
    double minLat = positions[0].latitude;
    double maxLat = positions[0].latitude;
    double minLng = positions[0].longitude;
    double maxLng = positions[0].longitude;
    
    for (final position in positions) {
      minLat = min(minLat, position.latitude);
      maxLat = max(maxLat, position.latitude);
      minLng = min(minLng, position.longitude);
      maxLng = max(maxLng, position.longitude);
    }
    
    return LatLngBounds(
      southwest: LatLng(minLat, minLng),
      northeast: LatLng(maxLat, maxLng),
    );
  }

  void _openNavigation(double lat, double lng, String label) async {
    if (!mounted) return;
    await RiderNavigationLauncher.showChooser(
      context: context,
      destLat: lat,
      destLng: lng,
      destinationLabel: label,
      originLat: _currentPosition?.latitude,
      originLng: _currentPosition?.longitude,
    );
  }

  String _getRouteTitle(RiderOrder order) {
    final lang = ref.read(appLanguageProvider);
    if (RiderRouteUtils.isEnRouteToPickup(order.status)) {
      return AppLocalization.translate('route_to_pickup', lang);
    }
    return order.serviceId == 3 || order.serviceId == 4
        ? AppLocalization.translate('route_to_delivery', lang)
        : AppLocalization.translate('route_to_dropoff', lang);
  }

  LatLng _getNavigationDestination(RiderOrder order) {
    return RiderRouteUtils.navigationTarget(order).destination;
  }

  String _getNavigationLabel(RiderOrder order) {
    return RiderRouteUtils.navigationTarget(order).navLabel;
  }

  Future<void> _refreshRoute(RiderOrder order) async {
    if (_currentPosition != null) {
      setState(() {
        _polylines.clear();
      });
      await _fetchRouteToOrder(order);
    }
  }

  Widget _buildBottomSheet() {
    final ordersState = ref.read(riderOrdersProvider);
    final currentOrder = widget.orderId != null
        ? RiderRouteUtils.findOrder(ordersState, widget.orderId!)
        : ordersState.activeOrder;

    return DraggableScrollableSheet(
      initialChildSize: 0.2, // Even smaller initial size
      minChildSize: 0.1, // Very small minimum
      maxChildSize: 0.7, // Allow larger expansion
      snap: true, // Enable snapping
      snapSizes: const [0.1, 0.2, 0.5, 0.7], // More snap positions
      builder: (context, scrollController) {
        return Container(
          decoration: BoxDecoration(
            color: context.surf(Colors.white),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.2),
                blurRadius: 10,
                offset: const Offset(0, -2),
              ),
            ],
          ),
          child: Column(
            children: [
              // Drag Handle
              Container(
                padding: EdgeInsets.symmetric(vertical: ResponsiveUtils.spacing(context, 8)),
                child: Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.surf(Colors.grey.shade300),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              ),
              
              // Scrollable Content
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollController,
                  child: Padding(
                    padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 16)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (currentOrder != null) ...[
                          Text(
                            AppLocalization.translate('order_id', ref.read(appLanguageProvider)).replaceAll('{{id}}', '${currentOrder.id}'),
                            style: TextStyle(
                              fontFamily: 'TT Fors',
                              fontSize: ResponsiveUtils.fontSize(context, 18),
                              fontWeight: FontWeight.bold,
                              color: context.acc(const Color(0xFF5F2D82)),
                            ),
                          ),
                          SizedBox(height: ResponsiveUtils.spacing(context, 8)),
                          
                          // Route Information
                          if (_polylines.isNotEmpty) ...[
                            Container(
                              padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 12)),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade50,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.blue.shade200),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.navigation,
                                    color: Colors.blue.shade700,
                                    size: ResponsiveUtils.fontSize(context, 20),
                                  ),
                                  SizedBox(width: ResponsiveUtils.spacing(context, 8)),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          _getRouteTitle(currentOrder),
                                          style: TextStyle(
                                            fontFamily: 'TT Fors',
                                            fontSize: ResponsiveUtils.fontSize(context, 14),
                                            fontWeight: FontWeight.w600,
                                            color: Colors.blue.shade700,
                                          ),
                                        ),
                                        Text(
                                          AppLocalization.translate('route_displayed', ref.read(appLanguageProvider)),
                                          style: TextStyle(
                                            fontFamily: 'TT Fors',
                                            fontSize: ResponsiveUtils.fontSize(context, 12),
                                            color: Colors.blue.shade600,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (_isLoadingRoute)
                                    SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        valueColor: AlwaysStoppedAnimation<Color>(Colors.blue.shade700),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            SizedBox(height: ResponsiveUtils.spacing(context, 12)),
                          ],
                          
                          // Navigation Buttons
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: () => _openNavigation(
                                    _getNavigationDestination(currentOrder).latitude,
                                    _getNavigationDestination(currentOrder).longitude,
                                    _getNavigationLabel(currentOrder),
                                  ),
                                  icon: const Icon(Icons.navigation, size: 18),
                                  label: Text(
                                    AppLocalization.translate('navigate_to', ref.read(appLanguageProvider)).replaceAll('{{address}}', _getNavigationLabel(currentOrder)),
                                    style: TextStyle(
                                      fontFamily: 'TT Fors',
                                      fontSize: ResponsiveUtils.fontSize(context, 12),
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF5F2D82),
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    padding: EdgeInsets.symmetric(
                                      vertical: ResponsiveUtils.spacing(context, 12),
                                    ),
                                  ),
                                ),
                              ),
                              SizedBox(width: ResponsiveUtils.spacing(context, 8)),
                              ElevatedButton.icon(
                                onPressed: () => _refreshRoute(currentOrder),
                                icon: _isLoadingRoute 
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                      ),
                                    )
                                  : const Icon(Icons.refresh, size: 18),
                                label: Text(
                                  AppLocalization.translate('refresh', ref.read(appLanguageProvider)),
                                  style: TextStyle(
                                    fontFamily: 'TT Fors',
                                    fontSize: ResponsiveUtils.fontSize(context, 12),
                                  ),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.blue.shade600,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: ResponsiveUtils.spacing(context, 16),
                                    vertical: ResponsiveUtils.spacing(context, 12),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          
                          SizedBox(height: ResponsiveUtils.spacing(context, 16)),
                          
                          // Pickup Section
                          _buildLocationCard(
                            icon: Icons.location_on,
                            title: currentOrder.serviceId == 3 || currentOrder.serviceId == 4
                                ? AppLocalization.translate('pick_up_from_merchant', ref.read(appLanguageProvider))
                                : AppLocalization.translate('pickup', ref.read(appLanguageProvider)),
                            address: currentOrder.pickupDisplay,
                            onNavigate: () => _openNavigation(
                              currentOrder.pickupLat,
                              currentOrder.pickupLng,
                              AppLocalization.translate('pickup', ref.read(appLanguageProvider)),
                            ),
                          ),
                          
                          SizedBox(height: ResponsiveUtils.spacing(context, 12)),
                          
                          // Dropoff Section
                          _buildLocationCard(
                            icon: Icons.flag,
                            title: currentOrder.serviceId == 3 || currentOrder.serviceId == 4
                                ? AppLocalization.translate('deliver_to_customer', ref.read(appLanguageProvider))
                                : AppLocalization.translate('dropoff', ref.read(appLanguageProvider)),
                            address: currentOrder.dropoffAddress,
                            onNavigate: () => _openNavigation(
                              currentOrder.dropoffLat,
                              currentOrder.dropoffLng,
                              AppLocalization.translate('delivery_address', ref.read(appLanguageProvider)),
                            ),
                          ),
                          
                          SizedBox(height: ResponsiveUtils.spacing(context, 16)),
                          
                          // Order Details
                          Container(
                            padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 12)),
                            decoration: BoxDecoration(
                              color: context.surf(Colors.grey.shade50),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  AppLocalization.translate('order_details', ref.read(appLanguageProvider)),
                                  style: TextStyle(
                                    fontFamily: 'TT Fors',
                                    fontSize: ResponsiveUtils.fontSize(context, 14),
                                    fontWeight: FontWeight.w600,
                                    color: context.acc(const Color(0xFF5F2D82)),
                                  ),
                                ),
                                SizedBox(height: ResponsiveUtils.spacing(context, 8)),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      AppLocalization.translate('estimated_fare', ref.read(appLanguageProvider)),
                                      style: TextStyle(
                                        fontFamily: 'TT Fors',
                                        fontSize: ResponsiveUtils.fontSize(context, 12),
                                        color: context.sub(Colors.grey.shade600),
                                      ),
                                    ),
                                    Text(
                                      '₱${currentOrder.estimatedFare.toStringAsFixed(2)}',
                                      style: TextStyle(
                                        fontFamily: 'TT Fors',
                                        fontSize: ResponsiveUtils.fontSize(context, 14),
                                        fontWeight: FontWeight.bold,
                                        color: context.acc(const Color(0xFF5F2D82)),
                                      ),
                                    ),
                                  ],
                                ),
                                SizedBox(height: ResponsiveUtils.spacing(context, 4)),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      AppLocalization.translate('distance', ref.read(appLanguageProvider)),
                                      style: TextStyle(
                                        fontFamily: 'TT Fors',
                                        fontSize: ResponsiveUtils.fontSize(context, 12),
                                        color: context.sub(Colors.grey.shade600),
                                      ),
                                    ),
                                    Text(
                                      '${(currentOrder.estimatedDistanceM / 1000).toStringAsFixed(1)} km',
                                      style: TextStyle(
                                        fontFamily: 'TT Fors',
                                        fontSize: ResponsiveUtils.fontSize(context, 14),
                                        fontWeight: FontWeight.bold,
                                        color: context.acc(const Color(0xFF5F2D82)),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ] else ...[
                          // No specific order - show general info
                          Text(
                            AppLocalization.translate('map_view', ref.read(appLanguageProvider)),
                            style: TextStyle(
                              fontFamily: 'TT Fors',
                              fontSize: ResponsiveUtils.fontSize(context, 18),
                              fontWeight: FontWeight.bold,
                              color: context.acc(const Color(0xFF5F2D82)),
                            ),
                          ),
                          SizedBox(height: ResponsiveUtils.spacing(context, 8)),
                          Text(
                            AppLocalization.translate('your_current_location', ref.read(appLanguageProvider)),
                            style: TextStyle(
                              fontFamily: 'TT Fors',
                              fontSize: ResponsiveUtils.fontSize(context, 14),
                              color: context.sub(Colors.grey.shade600),
                            ),
                          ),
                          SizedBox(height: ResponsiveUtils.spacing(context, 12)),
                          
                          // Duty Status
                          Consumer(
                            builder: (context, ref, child) {
                              final isOnDuty = ref.watch(riderDutyProvider);
                              return Container(
                                padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 12)),
                                decoration: BoxDecoration(
                                  color: isOnDuty ? Colors.green.shade50 : Colors.orange.shade50,
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: isOnDuty ? Colors.green.shade200 : Colors.orange.shade200,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isOnDuty ? Icons.check_circle : Icons.pause_circle,
                                      color: isOnDuty ? Colors.green : Colors.orange,
                                    ),
                                    SizedBox(width: ResponsiveUtils.spacing(context, 8)),
                                    Expanded(
                                      child: Text(
                                        isOnDuty
                                            ? AppLocalization.translate('you_are_on_duty', ref.read(appLanguageProvider))
                                            : AppLocalization.translate('you_are_off_duty', ref.read(appLanguageProvider)),
                                        style: TextStyle(
                                          fontFamily: 'TT Fors',
                                          fontSize: ResponsiveUtils.fontSize(context, 12),
                                          color: context.sub(Colors.grey.shade700),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLocationCard({
    required IconData icon,
    required String title,
    required String address,
    required VoidCallback onNavigate,
  }) {
    return Container(
      padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 12)),
      decoration: BoxDecoration(
        color: context.surf(Colors.white),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.brd(Colors.grey.shade200)),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            color: context.acc(const Color(0xFF5F2D82)),
            size: ResponsiveUtils.fontSize(context, 20),
          ),
          SizedBox(width: ResponsiveUtils.spacing(context, 12)),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: ResponsiveUtils.fontSize(context, 14),
                    fontWeight: FontWeight.w600,
                    color: context.acc(const Color(0xFF5F2D82)),
                  ),
                ),
                SizedBox(height: ResponsiveUtils.spacing(context, 4)),
                Text(
                  address,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: ResponsiveUtils.fontSize(context, 12),
                    color: context.sub(Colors.grey.shade600),
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          SizedBox(width: ResponsiveUtils.spacing(context, 8)),
          ElevatedButton(
            onPressed: onNavigate,
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF5F2D82),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              padding: EdgeInsets.symmetric(
                horizontal: ResponsiveUtils.spacing(context, 12),
                vertical: ResponsiveUtils.spacing(context, 8),
              ),
            ),
            child: Text(
              AppLocalization.translate('navigate', ref.read(appLanguageProvider)),
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: ResponsiveUtils.fontSize(context, 12),
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<RiderLocationState>(riderLocationProvider, (previous, next) {
      if (next.latitude == null || next.longitude == null || !mounted) return;
      if (previous?.latitude == next.latitude &&
          previous?.longitude == next.longitude) {
        return;
      }
      setState(() {
        _currentPosition =
            _positionFromCoords(next.latitude!, next.longitude!);
      });
      _updateMarkers();
      if (widget.orderId != null) {
        _fetchLiveTrackingData();
      }
    });
    // The order on screen moved on (picked up, cancelled, reassigned).
    ref.listen<String?>(
      riderOrdersProvider.select(
        (s) => widget.orderId == null
            ? s.activeOrder?.status
            : RiderRouteUtils.findOrder(s, widget.orderId!)?.status,
      ),
      (previous, next) {
        if (!mounted) return;
        if (next == null) setState(_polylines.clear);
        _updateMarkers();
      },
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.orderId != null
              ? AppLocalization.translate('order_navigation', ref.read(appLanguageProvider))
              : AppLocalization.translate('map_view_interactive', ref.read(appLanguageProvider)),
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 18),
            fontWeight: FontWeight.w600,
            color: context.acc(const Color(0xFF5F2D82)),
          ),
        ),
        backgroundColor: context.surf(Colors.white),
        elevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back, color: context.acc(Color(0xFF5F2D82))),
          onPressed: () {
            AppLogger.debug('🔙 Back button pressed');
            Navigator.pop(context);
          },
        ),
      ),
      body: Stack(
        children: [
          // ACTUAL GOOGLE MAPS - FIXED!
          GoogleMap(
            initialCameraPosition: CameraPosition(
              target: _currentPosition != null
                  ? LatLng(_currentPosition!.latitude, _currentPosition!.longitude)
                  : const LatLng(8.4542, 124.6319), // Cagayan de Oro default
              zoom: 14,
            ),
            
            // CRITICAL: Enable ALL interactive gestures for zoom and pan
            zoomGesturesEnabled: true,
            scrollGesturesEnabled: true,
            tiltGesturesEnabled: true,
            rotateGesturesEnabled: true,
            
            // Disable built-in controls to use custom ones
            zoomControlsEnabled: false,
            myLocationButtonEnabled: false,
            mapToolbarEnabled: false,
            compassEnabled: true,
            
            // Enable location features
            myLocationEnabled: true,
            
            // Add markers and polylines
            markers: _markers,
            polylines: _polylines,
            
            onMapCreated: (controller) async {
              if (mounted) {
                _mapController = controller;
                _mapReady = true;
                
                // Complete the completer
                if (!_controller.isCompleted) {
                  _controller.complete(controller);
                }
                
                _updateMarkers();
                
                // Fit bounds after a short delay to ensure markers are loaded
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  Future.delayed(const Duration(milliseconds: 500), () {
                    if (_markers.isNotEmpty && mounted) {
                      _fitBounds();
                    }
                  });
                });
                
                AppLogger.debug('🗺️ REAL Google Maps created and ready with ${_markers.length} markers');
                AppLogger.debug('🔑 Google Maps: ${SecretsConfig.googleMapsConfigStatus}');
                AppLogger.debug('📍 Current position: ${_currentPosition?.latitude}, ${_currentPosition?.longitude}');
                
                // Try to set a specific style to ensure map loads
                try {
                  await controller.setMapStyle(null); // Reset to default style
                  AppLogger.debug('✅ Map style set successfully');
                } catch (e) {
                  AppLogger.warn('Could not set map style: $e');
                }
              }
            },
            
            onTap: (LatLng position) {
              AppLogger.debug('🗺️ Google Maps tapped at: ${position.latitude}, ${position.longitude}');
            },
            
            onCameraMove: (CameraPosition position) {
              AppLogger.debug('📷 Google Maps camera moved - Zoom: ${position.zoom.toStringAsFixed(2)}');
            },
            
            onCameraIdle: () {
              AppLogger.debug('📷 Google Maps camera idle');
            },
          ),
          
          // Custom Zoom Controls - positioned to NOT overlap map interaction area
          Positioned(
            top: ResponsiveUtils.spacing(context, 16),
            right: ResponsiveUtils.spacing(context, 16),
            child: MapZoomControls(
              mapController: _mapController,
              onCenterMap: () {
                if (_currentPosition != null && _mapController != null) {
                  _mapController!.animateCamera(
                    CameraUpdate.newLatLngZoom(
                      LatLng(_currentPosition!.latitude, _currentPosition!.longitude),
                      15,
                    ),
                  );
                  AppLogger.debug('🎯 Map centered on current location');
                }
              },
            ),
          ),
          
          // Bottom sheet with order details
          if (widget.orderId != null) _buildBottomSheet(),
        ],
      ),
    );
  }
}
