import 'package:lesgo/core/theme/app_colors.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import '../../../widgets/widgets.dart';
import '../../../provider/main/booking/lesgo_location_provider.dart';
import '../../../provider/main/booking/lesgo_provider.dart';
import '../../../../core/services/lesly/lesly_booking_bus.dart';

class LesgoScreen extends ConsumerStatefulWidget {
  const LesgoScreen({super.key});

  @override
  ConsumerState<LesgoScreen> createState() => _LesgoScreenState();
}

class _LesgoScreenState extends ConsumerState<LesgoScreen> {
  final DraggableScrollableController _sheetController =
      DraggableScrollableController();
  LesgoNotifier? _notifier;

  // Item details controllers
  late final TextEditingController _itemLocationController;
  late final TextEditingController _itemWeightController;
  late final TextEditingController _pickupNotesController;
  late final TextEditingController _dropoffNotesController;

  @override
  void initState() {
    super.initState();
    _itemLocationController = TextEditingController();
    _itemWeightController = TextEditingController();
    _pickupNotesController = TextEditingController();
    _dropoffNotesController = TextEditingController();
    // Keep the provider in sync so handleBook sends what the user typed.
    _itemLocationController.addListener(
      () => ref
          .read(lesgoProvider.notifier)
          .setItemDescription(_itemLocationController.text),
    );
    _itemWeightController.addListener(
      () => ref
          .read(lesgoProvider.notifier)
          .setItemWeight(_itemWeightController.text),
    );
    _pickupNotesController.addListener(
      () => ref
          .read(lesgoProvider.notifier)
          .setPickupNotes(_pickupNotesController.text),
    );
    _dropoffNotesController.addListener(
      () => ref
          .read(lesgoProvider.notifier)
          .setDropoffNotes(_dropoffNotesController.text),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _notifier = ref.read(lesgoProvider.notifier);
        _notifier?.initialize();
        LeslyBookingBus.instance.register(_leslyTarget);
      }
    });
  }

  /// Lets Lesly press Book when the customer says "book now".
  late final LeslyBookingTarget _leslyTarget = LeslyBookingTarget(
    service: 'LesGo delivery',
    book: () async {
      if (mounted) await ref.read(lesgoProvider.notifier).handleBook(context);
    },
    readiness: () {
      final loc = ref.read(lesgoLocationProvider);
      final go = ref.read(lesgoProvider);
      if (loc.distanceInKm == null || loc.distanceInKm! <= 0) {
        return 'Pin your pickup and drop-off first, then say "book now".';
      }
      if (go.isLoadingFare || loc.isLoadingRoute) {
        return 'The fare is still loading. Try again in a moment.';
      }
      if (go.isBooking) return 'Already booking it.';
      return null;
    },
  );

  @override
  void dispose() {
    LeslyBookingBus.instance.unregister(_leslyTarget);
    _sheetController.dispose();
    _itemLocationController.dispose();
    _itemWeightController.dispose();
    _pickupNotesController.dispose();
    _dropoffNotesController.dispose();
    _notifier?.cleanup();
    super.dispose();
  }

  void _onMainMapCreated(GoogleMapController controller) {
    ref.read(lesgoProvider.notifier).setMapController(controller);
  }

  void _onOverlayMapCreated(GoogleMapController controller) {
    ref.read(lesgoProvider.notifier).setOverlayMapController(controller);
  }

  void _collapseSheet() {
    _notifier?.collapseSheet(_sheetController);
  }

  @override
  Widget build(BuildContext context) {
    final lesgoState = ref.watch(lesgoProvider);
    final notifier = ref.read(lesgoProvider.notifier);

    // Listen to location changes and handle route fetching
    ref.listen<LesgoLocationState>(lesgoLocationProvider, (previous, next) {
      notifier.handleLocationChange(previous, next);
    });

    return Scaffold(
      backgroundColor: AppColors.surface(context, Colors.white),
      appBar: lesgoState.isFullscreen
          ? null
          : const BookingServiceHeader(
              title: 'LesGo',
              orderStyle: true,
              action: SizedBox.shrink(),
            ),
      body: SafeArea(
        child: LesgoMainContent(
          sheetController: _sheetController,
          onMainMapCreated: _onMainMapCreated,
          onOverlayMapCreated: _onOverlayMapCreated,
          onCollapseSheet: _collapseSheet,
          itemLocationController: _itemLocationController,
          itemWeightController: _itemWeightController,
          onItemLocationChanged: notifier.updateItemDescription,
          onItemWeightChanged: notifier.updateItemWeight,
          pickupNotesController: _pickupNotesController,
          dropoffNotesController: _dropoffNotesController,
        ),
      ),
    );
  }
}
