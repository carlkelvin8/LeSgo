import 'package:lesgo/core/theme/app_colors.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/utils/order_contact_actions.dart';
import '../../../../core/utils/responsive_utils.dart';
import '../../../../core/utils/notification_helper.dart';
import '../../../../core/constants/routers/app_router.dart';
import '../../../../core/constants/routers/booking/booking_routes.dart';
import '../../../widgets/widgets.dart';
import '../../../widgets/tracking/driver_info_card.dart';
import '../../../widgets/orders/cancel_order_dialog.dart';
import '../../../provider/main/booking/driver_finding_provider.dart';
import 'simple_order_tracking_screen.dart';

class DriverFindingScreen extends ConsumerStatefulWidget {
  final String orderId;
  final String orderType;
  final Map<String, dynamic>? orderData;

  const DriverFindingScreen({
    super.key,
    required this.orderId,
    required this.orderType,
    this.orderData,
  });

  @override
  ConsumerState<DriverFindingScreen> createState() =>
      _DriverFindingScreenState();
}

class _DriverFindingScreenState extends ConsumerState<DriverFindingScreen> {
  late final DriverFindingNotifier _finding = ref.read(
    driverFindingProvider.notifier,
  );

  @override
  void initState() {
    super.initState();
    _finding;
    // Start finding driver
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref
          .read(driverFindingProvider.notifier)
          .startFindingDriver(widget.orderId, widget.orderType);
    });
  }

  @override
  void dispose() {
    _finding.stop(widget.orderId);
    super.dispose();
  }

  /// The order stays open, so go to the home screen, where it is listed.
  /// The booking form underneath would invite a second booking.
  void _leaveOrderOpen() {
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final findingState = ref.watch(driverFindingProvider);

    // Listen for driver found state and auto-navigate
    ref.listen<DriverFindingState>(driverFindingProvider, (previous, next) {
      if (next.driverFound &&
          !next.isSearching &&
          previous?.driverFound != true) {
        if (kDebugMode)
          debugPrint('Driver found! Auto-navigating to tracking screen...');
        // Show driver assigned notification
        if (next.driverName != null) {
          NotificationHelper.showDriverAssigned(
            context,
            orderId: widget.orderId,
            driverName: next.driverName!,
            vehicleNumber: next.driverPlateNumber ?? '',
          );
        }
        // Wait a moment to show the success message, then navigate
        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) {
            _navigateToTracking();
          }
        });
      }
    });

    return PopScope(
      canPop: findingState.closed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leaveOrderOpen();
      },
      child: Scaffold(
        backgroundColor: AppColors.surface(context, Colors.white),
        body: SafeArea(
          child: Column(
            children: [
              // Header
              _buildHeader(context),

              // Main Content
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: EdgeInsets.all(
                      ResponsiveUtils.spacing(context, 24),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (findingState.isSearching)
                          DriverFindingWidget(
                            orderId: widget.orderId,
                            orderType: widget.orderType,
                            takingLong: findingState.takingLong,
                            onLeave: _leaveOrderOpen,
                            onCancel: _handleCancelOrder,
                          )
                        else if (findingState.driverFound)
                          _buildDriverFoundWidget(context, findingState)
                        else if (findingState.error != null)
                          _buildErrorWidget(context, findingState),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Container(
      padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 16)),
      decoration: BoxDecoration(
        color: AppColors.surface(context, Colors.white),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: () => _handleCancelOrder(),
            icon: const Icon(Icons.arrow_back),
            color: AppColors.foreground(context, Colors.black87),
          ),
          Expanded(
            child: Text(
              'Finding your rider',
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: ResponsiveUtils.fontSize(context, 18),
                fontWeight: FontWeight.w600,
                color: AppColors.foreground(context, Colors.black87),
              ),
              textAlign: TextAlign.center,
            ),
          ),
          if (int.tryParse(widget.orderId) != null &&
              int.tryParse(widget.orderId)! > 0)
            IconButton(
              onPressed: () {
                final orderId = int.parse(widget.orderId);
                OrderContactActions.openOrderChat(
                  context,
                  orderId: orderId,
                  orderType: widget.orderType,
                  driverName: ref.read(driverFindingProvider).driverName,
                );
              },
              icon: const Icon(Icons.chat_bubble_outline),
              color: AppColors.accent(context, Color(0xFF5F2D82)),
              tooltip: 'Message',
            )
          else
            const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _buildDriverFoundWidget(
    BuildContext context,
    DriverFindingState state,
  ) {
    return Column(
      children: [
        // Success animation
        Container(
          width: ResponsiveUtils.spacing(context, 120),
          height: ResponsiveUtils.spacing(context, 120),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.green.withValues(alpha: 0.1),
          ),
          child: Icon(
            Icons.check_circle,
            color: Colors.green,
            size: ResponsiveUtils.fontSize(context, 60),
          ),
        ),

        SizedBox(height: ResponsiveUtils.spacing(context, 24)),

        Text(
          'Driver Found!',
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 24),
            fontWeight: FontWeight.w700,
            color: AppColors.foreground(context, Colors.black87),
          ),
        ),

        SizedBox(height: ResponsiveUtils.spacing(context, 8)),

        Text(
          'Your driver is on the way!',
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 14),
            color: AppColors.foreground(context, Colors.grey[600]!),
          ),
        ),

        if (state.driverInfo != null) ...[
          SizedBox(height: ResponsiveUtils.spacing(context, 24)),
          DriverInfoCard(
            driverInfo: state.driverInfo!,
            onChat: () {
              final orderId = int.tryParse(widget.orderId) ?? 0;
              OrderContactActions.openOrderChat(
                context,
                orderId: orderId,
                orderType: widget.orderType,
                driverName: state.driverName,
              );
            },
          ),
        ],

        SizedBox(height: ResponsiveUtils.spacing(context, 32)),

        ElevatedButton(
          onPressed: () => _navigateToTracking(),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.buttonFill(context),
            foregroundColor: AppColors.onButton(context),
            padding: EdgeInsets.symmetric(
              horizontal: ResponsiveUtils.spacing(context, 32),
              vertical: ResponsiveUtils.spacing(context, 16),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            'Track Order',
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: ResponsiveUtils.fontSize(context, 16),
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ),
        SizedBox(height: ResponsiveUtils.spacing(context, 12)),
        OutlinedButton(
          onPressed: () {
            final orderId = int.tryParse(widget.orderId) ?? 0;
            OrderContactActions.openOrderChat(
              context,
              orderId: orderId,
              orderType: widget.orderType,
              driverName: state.driverName,
            );
          },
          style: OutlinedButton.styleFrom(
            side: BorderSide(
              color: AppColors.accent(context, const Color(0xFF5F2D82)),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: ResponsiveUtils.spacing(context, 32),
              vertical: ResponsiveUtils.spacing(context, 16),
            ),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            'Message Driver',
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: ResponsiveUtils.fontSize(context, 16),
              fontWeight: FontWeight.w600,
              color: AppColors.accent(context, Color(0xFF5F2D82)),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildErrorWidget(BuildContext context, DriverFindingState state) {
    return Column(
      children: [
        Icon(
          Icons.error_outline,
          color: Colors.red,
          size: ResponsiveUtils.fontSize(context, 60),
        ),

        SizedBox(height: ResponsiveUtils.spacing(context, 24)),

        Text(
          state.closed ? 'Order cancelled' : 'Could not check your order',
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 20),
            fontWeight: FontWeight.w700,
            color: AppColors.foreground(context, Colors.black87),
          ),
        ),

        SizedBox(height: ResponsiveUtils.spacing(context, 12)),

        Text(
          state.closed
              ? state.error!
              : '${state.error!}\nYour order may still be open. Check it on the '
                    'home screen before booking again.',
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: ResponsiveUtils.fontSize(context, 14),
            color: AppColors.foreground(context, Colors.grey[600]!),
          ),
          textAlign: TextAlign.center,
        ),

        SizedBox(height: ResponsiveUtils.spacing(context, 32)),

        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            TextButton(
              onPressed: state.closed
                  ? () => Navigator.pop(context)
                  : _leaveOrderOpen,
              child: Text(
                state.closed ? 'Go Back' : 'Go to Home',
                style: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: ResponsiveUtils.fontSize(context, 14),
                  color: AppColors.foreground(context, Colors.grey[600]!),
                ),
              ),
            ),
            if (!state.closed)
              ElevatedButton(
                onPressed: () => _retryFindingDriver(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.buttonFill(context),
                  foregroundColor: AppColors.onButton(context),
                ),
                child: Text(
                  'Try Again',
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: ResponsiveUtils.fontSize(context, 14),
                    fontWeight: FontWeight.w600,
                    color: Colors.white,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Future<void> _handleCancelOrder() async {
    // Same reason-based dialog as every other order screen.
    final reason = await showDialog<String>(
      context: context,
      builder: (context) => const CancelOrderDialog(),
    );

    if (reason == null || !mounted) return;

    final success = await ref
        .read(driverFindingProvider.notifier)
        .cancelOrder(widget.orderId, reason: reason);

    if (!mounted) return;

    if (success) {
      Navigator.pop(context);
      return;
    }

    final error = ref.read(driverFindingProvider).error;
    if (error != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(error), backgroundColor: Colors.red),
      );
    }
  }

  void _retryFindingDriver() {
    ref
        .read(driverFindingProvider.notifier)
        .startFindingDriver(widget.orderId, widget.orderType);
  }

  void _navigateToTracking() {
    // Navigate to appropriate tracking screen based on order type
    if (widget.orderType.toLowerCase().contains('lesbuy')) {
      AppRouter.pushReplacement(
        context,
        BookingRoutes.lesbuyOrderTracking,
        arguments: {
          'orderId': widget.orderId,
          'orderType': widget.orderType,
          'orderData': widget.orderData,
        },
      );
    } else if (widget.orderType.toLowerCase().contains('leseat')) {
      AppRouter.pushReplacement(
        context,
        BookingRoutes.leseatOrderTracking,
        arguments: {
          'orderId': widget.orderId,
          'orderType': widget.orderType,
          'orderData': widget.orderData,
        },
      );
    } else if (widget.orderType.toLowerCase().contains('lesgo')) {
      AppRouter.pushReplacement(
        context,
        BookingRoutes.lesgoOrderTracking,
        arguments: {
          'orderId': widget.orderId,
          'orderType': widget.orderType,
          'orderData': widget.orderData,
        },
      );
    } else {
      final orderId = int.tryParse(widget.orderId);
      if (orderId != null) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => SimpleOrderTrackingScreen(orderId: orderId),
          ),
        );
      }
    }
  }
}
