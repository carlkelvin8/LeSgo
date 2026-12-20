import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
// Keeps the native map offline, like manual_pickup_map_test.dart.
// ignore: depend_on_referenced_packages
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/core/network/dio_client.dart';
import 'package:lesgo/core/utils/lesbuy_dropoff.dart';
import 'package:lesgo/data/data_source/dto/order/create_order_request_dto.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo/data/data_source/voucher_remote_datasource.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_provider.dart';
import 'package:lesgo/presentation/widgets/booking/lesbuy/lesbuy_dropoff_section.dart';
import 'package:lesgo/presentation/widgets/booking/lesbuy/manual_order/manual_pickup_section.dart';
import 'package:lesgo/presentation/widgets/location/address_details_sheet.dart';
import 'package:lesgo/presentation/widgets/widgets.dart';

class _OfflineMap extends GoogleMapsFlutterPlatform {
  @override
  Widget buildViewWithConfiguration(
    int creationId,
    PlatformViewCreatedCallback onPlatformViewCreated, {
    required MapWidgetConfiguration widgetConfiguration,
    MapConfiguration mapConfiguration = const MapConfiguration(),
    MapObjects mapObjects = const MapObjects(),
  }) => const SizedBox.expand();
}

class _Client implements DioClient {
  _Client(this.dio);
  @override
  final Dio dio;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Orders implements OrderRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Vouchers implements VoucherRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _oldPin = LatLng(18.60, 121.07);
const _searched = LatLng(18.36, 121.64);

Map<String, String> _parts(String street) => {
  'route': street,
  'sublocality': 'Centro',
  'locality': 'Aparri',
};

/// The two bookings that choose a place on the full-screen map.
class _Booking {
  const _Booking(this.name, this.content, this.open, this.destination);
  final String name;
  final Widget Function() content;
  final Future<void> Function(ProviderContainer) open;
  final LatLng? Function(ProviderContainer) destination;
}

final _bookings = [
  _Booking(
    'LesGo',
    () => LesgoMainContent(
      sheetController: DraggableScrollableController(),
      onMainMapCreated: (_) {},
      onOverlayMapCreated: (_) {},
      onCollapseSheet: () {},
      itemLocationController: TextEditingController(),
      itemWeightController: TextEditingController(),
    ),
    (c) async {
      await c
          .read(lesgoLocationProvider.notifier)
          .updateDestinationWithAddress(_oldPin, 'Old St', _parts('Old St'));
      c.read(lesgoProvider.notifier).openDestinationSelection();
    },
    (c) => c.read(lesgoLocationProvider).destinationLocation,
  ),
  _Booking(
    'LesRide',
    () => LesrideMainContent(
      sheetController: DraggableScrollableController(),
      onMainMapCreated: (_) {},
      onOverlayMapCreated: (_) {},
      onCollapseSheet: () {},
    ),
    (c) async {
      await c
          .read(lesrideLocationProvider.notifier)
          .updateDestinationWithAddress(_oldPin, 'Old St', _parts('Old St'));
      c.read(lesrideProvider.notifier).openDestinationSelection();
    },
    (c) => c.read(lesrideLocationProvider).destinationLocation,
  ),
];

void main() {
  late Completer<Map<String, dynamic>> details;

  setUp(() {
    final original = GoogleMapsFlutterPlatform.instance;
    GoogleMapsFlutterPlatform.instance = _OfflineMap();
    addTearDown(() => GoogleMapsFlutterPlatform.instance = original);
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) async {
            final data = options.path.endsWith('autocomplete')
                ? <String, dynamic>{
                    'status': 'OK',
                    'predictions': [
                      {
                        'place_id': 'mall',
                        'description': 'New Mall, Aparri',
                        'structured_formatting': {'main_text': 'New Mall'},
                      },
                    ],
                  }
                : await details.future;
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: data,
              ),
            );
          },
        ),
      );
    getIt.registerSingleton<DioClient>(_Client(dio));
    getIt.registerSingleton<OrderRemoteDataSource>(_Orders());
    getIt.registerSingleton<VoucherRemoteDataSource>(_Vouchers());
    addTearDown(getIt.reset);
  });

  void answerDetails() => details.complete({
    'status': 'OK',
    'result': {
      'formatted_address': 'New Mall, Mall Road, Aparri',
      'geometry': {
        'location': {'lat': _searched.latitude, 'lng': _searched.longitude},
      },
      'address_components': [
        {
          'long_name': 'Mall Road',
          'types': ['route'],
        },
        {
          'long_name': 'Centro',
          'types': ['sublocality'],
        },
        {
          'long_name': 'Aparri',
          'types': ['locality'],
        },
      ],
    },
  });

  final confirm = find.widgetWithText(PrimaryButton, 'Confirm location');
  final anyConfirm = find.byType(PrimaryButton);

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pickFromSearch(WidgetTester tester) async {
    // Created here, not in setUp, so it completes on the test's fake clock.
    details = Completer();
    await tester.enterText(
      find.descendant(
        of: find.byType(MapSearchBar),
        matching: find.byType(TextField),
      ),
      'New Mall',
    );
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'New Mall'));
    await tester.pump();
  }

  Future<ProviderContainer> searchAndPick(
    WidgetTester tester,
    _Booking booking,
  ) async {
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await booking.open(container);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(home: Scaffold(body: booking.content())),
      ),
    );
    await pickFromSearch(tester);
    return container;
  }

  for (final (name, screen, button) in [
    (
      'LesBuy drop-off',
      LesbuyDropoffMap(
        initialCenter: _oldPin,
        existing: LesbuyDropoff.pinned(
          OrderAddressDto(
            address: 'Old St, Aparri',
            lat: _oldPin.latitude,
            lng: _oldPin.longitude,
          ),
        ),
      ),
      'Use this drop-off',
    ),
    ('LesBuy store', const ManualPickupScreen(), 'Save pickup point'),
  ]) {
    testWidgets('$name cannot be saved while a place is loading', (t) async {
      t.view.physicalSize = const Size(900, 2000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(ProviderScope(child: MaterialApp(home: screen)));
      await pickFromSearch(t);

      VoidCallback? save() => t
          .widget<FilledButton>(find.widgetWithText(FilledButton, button))
          .onPressed;
      expect(save(), isNull);
      answerDetails();
      await settle(t);
      expect(save(), isNotNull);
      expect(
        t.widget<GoogleMap>(find.byType(GoogleMap)).markers.single.position,
        _searched,
      );
    });
  }

  for (final booking in _bookings) {
    group(booking.name, () {
      testWidgets('confirms the searched place, not the old pin', (t) async {
        final container = await searchAndPick(t, booking);
        answerDetails();
        await settle(t);
        await t.tap(confirm);
        await settle(t);

        expect(booking.destination(container), _searched);
        expect(find.byType(AddressDetailsSheet), findsOneWidget);
        expect(find.text('Mall Road'), findsOneWidget);
      });

      testWidgets('cannot confirm while the place is loading', (t) async {
        await searchAndPick(t, booking);
        expect(t.widget<PrimaryButton>(anyConfirm).onPressed, isNull);
        answerDetails();
        await settle(t);
        expect(t.widget<PrimaryButton>(anyConfirm).onPressed, isNotNull);
      });

      testWidgets('says so when the place cannot be loaded', (t) async {
        final container = await searchAndPick(t, booking);
        details.complete({'status': 'UNKNOWN_ERROR'});
        await settle(t);

        expect(find.textContaining('The pin has not moved'), findsOneWidget);
        expect(
          t.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty,
          reason: 'the field must not name a place the pin is not on',
        );
        expect(booking.destination(container), _oldPin);
        expect(t.widget<PrimaryButton>(anyConfirm).onPressed, isNotNull);
      });

      testWidgets('closing the map drops a place still loading', (t) async {
        final container = await searchAndPick(t, booking);
        await t.tap(find.byIcon(Icons.close));
        await t.pump();
        answerDetails();
        await settle(t);

        expect(booking.destination(container), _oldPin);
      });
    });
  }
}
