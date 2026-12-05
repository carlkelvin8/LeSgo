import 'package:lesgo/core/theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../widgets/widgets.dart';
import '../../../provider/main/booking/lesride_location_provider.dart';
import '../../../provider/main/booking/lesride_provider.dart';
import '../../../../core/services/lesly/lesly_booking_bus.dart';

class LesrideScreen extends ConsumerStatefulWidget {
  const LesrideScreen({super.key});

  @override
  ConsumerState<LesrideScreen> createState() => _LesrideScreenState();
}

class _LesrideScreenState extends ConsumerState<LesrideScreen> {
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  LesrideNotifier? _notifier;

  /// Lets Lesly press Book when the customer says "book now".
  late final LeslyBookingTarget _leslyTarget = LeslyBookingTarget(
    service: 'LesRide',
    // handleBook shows the booking summary first.
    confirmOnScreen: true,
    book: () async {
      if (mounted) await ref.read(lesrideProvider.notifier).handleBook(context);
    },
    readiness: () {
      final loc = ref.read(lesrideLocationProvider);
      final ride = ref.read(lesrideProvider);
      if (loc.distanceInKm == null || loc.distanceInKm! <= 0) {
        return 'Pin your pickup and drop-off first, then say "book now".';
      }
      if (ride.isLoadingFare) return 'The fare is still loading. Try again in a moment.';
      if (ride.isBooking) return 'Already booking it.';
      return null;
    },
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _notifier = ref.read(lesrideProvider.notifier);
        _notifier?.initialize();
        LeslyBookingBus.instance.register(_leslyTarget);
      }
    });
  }

  @override
  void dispose() {
    LeslyBookingBus.instance.unregister(_leslyTarget);
    _sheetController.dispose();
    _notifier?.cleanup();
    super.dispose();
  }

  void _onMainMapCreated(GoogleMapController controller) {
    ref.read(lesrideProvider.notifier).setMapController(controller);
  }

  void _onOverlayMapCreated(GoogleMapController controller) {
    ref.read(lesrideProvider.notifier).setOverlayMapController(controller);
  }

  void _collapseSheet() {
    _notifier?.collapseSheet(_sheetController);
  }

  @override
  Widget build(BuildContext context) {
    final lesrideState = ref.watch(lesrideProvider);
    final notifier = ref.read(lesrideProvider.notifier);

    // Listen to location changes and handle route fetching
    ref.listen<LesrideLocationState>(lesrideLocationProvider, (previous, next) {
      notifier.handleLocationChange(previous, next);
    });

    return Scaffold(
      backgroundColor: AppColors.surface(context, Colors.white),
      appBar: lesrideState.isFullscreen
          ? null
          : const BookingServiceHeader(title: 'LesRide', orderStyle: true),
      body: SafeArea(
        child: LesrideMainContent(
          sheetController: _sheetController,
          onMainMapCreated: _onMainMapCreated,
          onOverlayMapCreated: _onOverlayMapCreated,
          onCollapseSheet: _collapseSheet,
        ),
      ),
    );
  }
}
