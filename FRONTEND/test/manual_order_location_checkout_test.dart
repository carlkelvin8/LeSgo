import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' show GoogleMap;
// ignore: depend_on_referenced_packages
import 'package:google_maps_flutter_platform_interface/google_maps_flutter_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/core/constants/routers/booking/booking_router.dart';
import 'package:lesgo/core/di/local_storage_service.dart';
import 'package:lesgo/core/services/connectivity_service.dart';
import 'package:lesgo/core/services/address_geocoder.dart';
import 'package:lesgo/core/utils/lesbuy_dropoff.dart';
import 'package:lesgo/core/utils/lesbuy_manual_delivery_utils.dart';
import 'package:lesgo/core/utils/ph_address.dart';
import 'package:lesgo/data/data_source/dto/partner/store_branch.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo/data/data_source/partner_remote_datasource.dart';
import 'package:lesgo/data/data_source/voucher_remote_datasource.dart';
import 'package:lesgo/data/data_source/dto/order/create_order_request_dto.dart';
import 'package:lesgo/data/data_source/dto/order/orders_response_dto.dart';
import 'package:lesgo/domain/use_cases/login_usecase.dart';
import 'package:lesgo/domain/use_cases/logout_usecase.dart';
import 'package:lesgo/domain/entities/booking/lesbuy/cart_item.dart';
import 'package:lesgo/domain/entities/booking/lesbuy/product.dart';
import 'package:lesgo/presentation/provider/auth/auth_provider.dart';
import 'package:lesgo/presentation/provider/main/address/address_provider.dart';
import 'package:lesgo/presentation/provider/main/profile/profile_provider.dart';
import 'package:lesgo/presentation/provider/main/lespay/lespay_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesbuy/manual_order_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesbuy/lesbuy_checkout_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesbuy/store_detail_provider.dart';
import 'package:lesgo/presentation/screens/main/booking/lesbuy/manual_order_screen.dart';
import 'package:lesgo/presentation/screens/main/booking/lesbuy/store_cart_screen.dart';
import 'package:lesgo/presentation/widgets/booking/lesbuy/lesbuy_dropoff_section.dart';
import 'package:lesgo/presentation/widgets/global/googlemaps/map_search_bar.dart';
import 'package:lesgo/presentation/widgets/location/address_details_sheet.dart';
import 'manual_pickup_map_test.dart' show delivery;

class _Orders implements OrderRemoteDataSource {
  CreateOrderRequestDto? submitted;
  final quotes = <(LatLng, Completer<double?>)>[];
  final quotedValues = <double?>[];

  @override
  Future<double?> getFareEstimateRaw({
    required int serviceId,
    required int estimatedDistanceM,
    required double pickupLat,
    required double pickupLng,
    required double dropoffLat,
    required double dropoffLng,
    double? estimatedWeightKg,
    String? vehicleType,
    double? orderValue,
  }) {
    quotedValues.add(orderValue);
    final pending = Completer<double?>();
    quotes.add((LatLng(dropoffLat, dropoffLng), pending));
    return pending.future;
  }

  @override
  Future<OrdersResponseDto> getOrders({
    String? status,
    String? paymentStatus,
    int? serviceId,
    int perPage = 20,
    int page = 1,
  }) async => OrdersResponseDto(success: true, data: []);
  @override
  Future<OrderResponseDto> createOrder(CreateOrderRequestDto request) async {
    submitted = request;
    throw StateError('Offline test stops at the API boundary');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Partners implements PartnerRemoteDataSource {
  @override
  Future<List<StoreBranch>> getBranches(int partnerId) async => const [
    StoreBranch(
      id: 10,
      name: 'Branch A',
      address: 'Market A',
      latitude: 14.736,
      longitude: 121.058,
    ),
    StoreBranch(
      id: 11,
      name: 'Branch B',
      address: 'Market B',
      latitude: 14.739,
      longitude: 121.059,
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Vouchers implements VoucherRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Login implements LoginUseCase {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Logout implements LogoutUseCase {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Storage implements LocalStorageService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Online implements ConnectivityService {
  @override
  bool get isConnected => true;
  @override
  Future<bool> checkConnection() async => true;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Profile extends ProfileNotifier {
  @override
  Future<void> loadProfile() async {}
}

class _Wallet extends LespayNotifier {
  @override
  Future<void> refreshBalance() async {}
}

class _StoreCart extends StoreDetailNotifier {
  _StoreCart() {
    state = StoreDetailState(
      partnerStoreId: '5',
      storeName: 'Grocer',
      cartItems: [
        LesbuyCartItem(
          product: Product(
            id: '1',
            name: 'Rice',
            description: '',
            price: 199,
            imagePath: '',
            categoryId: 'pantry',
          ),
          quantity: 1,
        ),
      ],
    );
  }
}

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

class _DropoffGeocoder extends AddressGeocoder {
  final replies = <LatLng, Completer<PhAddress?>>{};

  @override
  Future<PhAddress?> reverse(LatLng location) =>
      replies.putIfAbsent(location, Completer<PhAddress?>.new).future;
}

const confirmedDropoff =
    'Recipient office, 5 Main Street, Brgy. Holy Spirit, Quezon City, '
    'Metro Manila (Landmark: Blue gate)';

void main() {
  testWidgets(
    'map tap keeps the latest drop-off when geocoding completes out of order',
    (tester) async {
      final originalMap = GoogleMapsFlutterPlatform.instance;
      GoogleMapsFlutterPlatform.instance = _OfflineMap();
      addTearDown(() => GoogleMapsFlutterPlatform.instance = originalMap);
      final geocoder = _DropoffGeocoder();
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: LesbuyDropoffMap(
              initialCenter: const LatLng(14.72, 121.04),
              geocoder: geocoder,
            ),
          ),
        ),
      );
      final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
      const before = LatLng(14.71, 121.03);
      const latest = LatLng(14.73, 121.05);
      map.onTap!(before);
      map.onTap!(latest);
      geocoder.replies[latest]!.complete(
        const PhAddress(street: 'New drop-off street'),
      );
      await tester.pump();
      geocoder.replies[before]!.complete(
        const PhAddress(street: 'Old drop-off street'),
      );
      await tester.pump();
      expect(find.text('New drop-off street'), findsOneWidget);
      expect(find.text('Old drop-off street'), findsNothing);
      expect(
        tester
            .widget<GoogleMap>(find.byType(GoogleMap))
            .markers
            .single
            .position,
        latest,
      );
    },
  );

  for (final flow in ['manual', 'manual cart', 'store cart']) {
    testWidgets(
      '$flow checkout submits the pinned drop-off without changing the saved address',
      (tester) async {
        final cart = flow != 'manual';
        final store = flow == 'store cart';
        final originalMap = GoogleMapsFlutterPlatform.instance;
        GoogleMapsFlutterPlatform.instance = _OfflineMap();
        addTearDown(() => GoogleMapsFlutterPlatform.instance = originalMap);
        SharedPreferences.setMockInitialValues({});
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final orders = _Orders();
        getIt.registerSingleton<OrderRemoteDataSource>(orders);
        getIt.registerSingleton<PartnerRemoteDataSource>(_Partners());
        getIt.registerSingleton<VoucherRemoteDataSource>(_Vouchers());
        getIt.registerSingleton<ConnectivityService>(_Online());
        addTearDown(getIt.reset);
        final container = ProviderContainer(
          overrides: [
            profileProvider.overrideWith((_) => _Profile()),
            authProvider.overrideWith(
              (_) => AuthNotifier(_Login(), _Logout(), _Storage()),
            ),
            lespayProvider.overrideWith((_) => _Wallet()),
            if (store) storeDetailProvider.overrideWith((_) => _StoreCart()),
          ],
        );
        addTearDown(container.dispose);
        final manual = container.read(manualOrderProvider.notifier);
        if (!store) {
          manual.addItem('Rice', 'Buy at specified shop', 1);
          manual.setPickupLocation(
            'SM Fairview, Quirino Highway, Quezon City',
            14.736,
            121.058,
          );
        }
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              onGenerateRoute: BookingRouter.onGenerateRoute,
              home: store ? const StoreCartScreen() : const ManualOrderScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(store ? 'Checkout' : 'Checkout Now').last);
        await tester.pumpAndSettle();
        expect(orders.submitted, isNull);
        expect(
          find.text(LesbuyManualDeliveryUtils.missingDeliveryMessage),
          findsOneWidget,
        );
        expect(orders.quotes, isEmpty);
        // The manual cart can order with no saved address at all.
        if (flow != 'manual cart') {
          container.read(addressProvider.notifier).selectAddress(delivery());
        }
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Pin drop-off on map'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('Pin drop-off on map'));
        await tester.pumpAndSettle();
        expect(find.byType(LesbuyDropoffMap), findsOneWidget);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Use this drop-off'),
              )
              .onPressed,
          isNull,
        );
        final search = tester.widget<MapSearchBar>(find.byType(MapSearchBar));
        search.onPlaceSelected(
          const LatLng(14.75, 121.065),
          'Recipient office, 5 Main Street, Brgy. Holy Spirit, Quezon City, Metro Manila',
          {},
        );
        await tester.pump();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Recipient name (optional)'),
          'Alex Recipient',
        );
        final phone = find.widgetWithText(
          TextFormField,
          'Recipient phone (optional)',
        );
        final use = find.text('Use this drop-off');
        await tester.enterText(phone, '12345');
        await tester.ensureVisible(use);
        await tester.tap(use);
        await tester.pumpAndSettle();
        expect(find.byType(AddressDetailsSheet), findsNothing);
        await tester.enterText(phone, '09123456789');
        await tester.pump();
        await tester.ensureVisible(use);
        await tester.tap(use);
        await tester.pumpAndSettle();
        // The same confirmation sheet every other pinned address goes through.
        final landmark = find.widgetWithText(
          TextFormField,
          'Landmark (optional)',
        );
        await tester.ensureVisible(landmark);
        await tester.enterText(landmark, 'Blue gate');
        await tester.pump();
        final confirm = find.text('Confirm address');
        await tester.ensureVisible(confirm);
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(find.text(confirmedDropoff), findsOneWidget);
        if (flow == 'manual cart') {
          await tester.tap(find.text('Add to Cart'));
          await tester.pumpAndSettle();
          expect(find.byType(StoreCartScreen), findsOneWidget);
          expect(find.text(confirmedDropoff), findsOneWidget);
          // Adding more items from the cart and coming back keeps the pin.
          await tester.scrollUntilVisible(
            find.text('Add more items'),
            -250,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.tap(find.text('Add more items'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(ManualOrderScreen), findsOneWidget);
          manual.addItem('Eggs', '', 1);
          await tester.pumpAndSettle();
          // A recipient corrected there must be the one the cart then uses.
          await tester.scrollUntilVisible(
            find.byType(LesbuyDropoffSection),
            250,
            scrollable: find.byType(Scrollable).first,
          );
          final section = tester.widget<LesbuyDropoffSection>(
            find.byType(LesbuyDropoffSection),
          );
          final pin = section.selection!.pin!;
          section.onSelected(
            LesbuyDropoff.pinned(
              OrderAddressDto(
                address: pin.address,
                lat: pin.lat,
                lng: pin.lng,
                contactName: pin.contactName,
                contactPhone: '09999999999',
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Add to Cart'));
          await tester.pumpAndSettle();
          expect(find.byType(StoreCartScreen), findsOneWidget);
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
        }
        if (store) {
          expect(orders.quotes.first.$1, const LatLng(14.72, 121.04));
          expect(orders.quotes.last.$1, const LatLng(14.75, 121.065));
          expect(
            container.read(lesbuyCheckoutProvider).deliveryFeeKnown,
            isFalse,
          );
          // No delivery fee, no order; the customer can retry.
          orders.quotes.last.$2.completeError(StateError('fare failed'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('Checkout').last);
          await tester.pumpAndSettle();
          expect(orders.submitted, isNull);
          final failed = orders.quotes.length;
          await tester.tap(find.text('Retry'));
          await tester.pump();
          expect(orders.quotes.length, failed + 1);
          expect(orders.quotes.last.$1, const LatLng(14.75, 121.065));
          orders.quotes.last.$2.complete(72);
          await tester.pumpAndSettle();
          for (final (_, pending) in orders.quotes.take(
            orders.quotes.length - 1,
          )) {
            if (!pending.isCompleted) pending.complete(41);
          }
          await tester.pumpAndSettle();
          expect(container.read(lesbuyCheckoutProvider).deliveryFee, 72);
        }
        await tester.tap(find.text(cart ? 'Checkout' : 'Checkout Now').last);
        await tester.pumpAndSettle();
        final request = orders.submitted!;
        if (store) {
          expect(request.partnerBranchId, isNotNull);
          expect(request.items!.single.source, 'store');
        } else {
          expect(
            request.pickup.address,
            'SM Fairview, Quirino Highway, Quezon City',
          );
          expect(request.pickup.lat, 14.736);
          expect(request.pickup.lng, 121.058);
          expect(request.items!.every((i) => i.source == 'manual'), isTrue);
          expect(container.read(manualOrderProvider).hasPickupLocation, isTrue);
        }
        expect(request.dropoff.address, confirmedDropoff);
        expect(request.dropoff.lat, 14.75);
        expect(request.dropoff.lng, 121.065);
        expect(request.dropoff.contactName, 'Alex Recipient');
        expect(
          request.dropoff.contactPhone,
          flow == 'manual cart' ? '09999999999' : '09123456789',
        );
        final saved = container.read(addressProvider);
        expect(saved.addresses, isEmpty);
        expect(
          saved.deliveryAddress?.addressLine1,
          flow == 'manual cart' ? null : 'Customer home',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('changing the basket requotes delivery before checkout', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final orders = _Orders();
    getIt.registerSingleton<OrderRemoteDataSource>(orders);
    getIt.registerSingleton<PartnerRemoteDataSource>(_Partners());
    getIt.registerSingleton<VoucherRemoteDataSource>(_Vouchers());
    getIt.registerSingleton<ConnectivityService>(_Online());
    addTearDown(getIt.reset);
    final container = ProviderContainer(
      overrides: [
        profileProvider.overrideWith((_) => _Profile()),
        authProvider.overrideWith(
          (_) => AuthNotifier(_Login(), _Logout(), _Storage()),
        ),
        lespayProvider.overrideWith((_) => _Wallet()),
        storeDetailProvider.overrideWith((_) => _StoreCart()),
      ],
    );
    addTearDown(container.dispose);
    container.read(addressProvider.notifier).selectAddress(delivery());
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: StoreCartScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(orders.quotedValues, [199]);
    orders.quotes.last.$2.complete(75);
    await tester.pumpAndSettle();

    final cart = container.read(storeDetailProvider.notifier);
    final rice = container.read(storeDetailProvider).cartItems.single.product;
    cart.updateCartItemQuantity(rice, 2);
    cart.updateCartItemQuantity(rice, 3);
    await tester.pump();
    // The fee quoted for one sack must not be accepted for three.
    await tester.tap(find.text('Checkout').last);
    await tester.pump();
    expect(orders.submitted, isNull);

    await tester.pump(const Duration(seconds: 1));
    // Quick taps ask once, for the basket the customer ended up with.
    expect(orders.quotedValues, [199, 597]);
    orders.quotes.last.$2.complete(90);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(container.read(lesbuyCheckoutProvider).deliveryFee, 90);
    await tester.tap(find.text('Checkout').last);
    await tester.pumpAndSettle();
    expect(orders.submitted, isNotNull);

    // Emptying the cart has nothing to quote.
    await cart.clearCart();
    await tester.pump(const Duration(seconds: 1));
    expect(orders.quotedValues, [199, 597]);
    await tester.pump(const Duration(seconds: 10));
  });

  test('a quote only holds for its own drop-off and basket', () async {
    final orders = _Orders();
    getIt.registerSingleton<OrderRemoteDataSource>(orders);
    getIt.registerSingleton<PartnerRemoteDataSource>(_Partners());
    getIt.registerSingleton<VoucherRemoteDataSource>(_Vouchers());
    addTearDown(getIt.reset);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    OrderAddressDto at(double lat) =>
        OrderAddressDto(address: 'Home', lat: lat, lng: 121.06);
    // Adding up centavos must not push a P500 basket into the next fee tier.
    final quote = container
        .read(lesbuyCheckoutProvider.notifier)
        .refreshDeliveryFee(dropoff: at(14.75), orderValue: 500.00000000000006);
    orders.quotes.single.$2.complete(75);
    await quote;
    expect(orders.quotedValues, [500]);
    final state = container.read(lesbuyCheckoutProvider);
    expect(state.hasQuoteFor(at(14.75), orderValue: 500), isTrue);
    expect(state.hasQuoteFor(at(14.75), orderValue: 501), isFalse);
    expect(state.hasQuoteFor(at(14.76), orderValue: 500), isFalse);
    expect(state.hasQuoteFor(null, orderValue: 500), isFalse);
  });

  testWidgets('editing a pinned drop-off starts from its confirmed details', (
    tester,
  ) async {
    final originalMap = GoogleMapsFlutterPlatform.instance;
    GoogleMapsFlutterPlatform.instance = _OfflineMap();
    addTearDown(() => GoogleMapsFlutterPlatform.instance = originalMap);
    tester.view.physicalSize = const Size(900, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    LesbuyDropoff? result;
    const details = PhAddress(
      block: '14',
      lot: '9',
      barangay: 'Holy Spirit',
      city: 'Quezon City',
      landmark: 'Blue gate',
    );
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await Navigator.of(context).push<LesbuyDropoff>(
                  MaterialPageRoute(
                    builder: (_) => LesbuyDropoffMap(
                      initialCenter: const LatLng(14.75, 121.065),
                      existing: LesbuyDropoff.pinned(
                        OrderAddressDto(
                          address: 'text',
                          lat: 14.75,
                          lng: 121.065,
                          contactName: 'Alex',
                        ),
                        details: details,
                      ),
                    ),
                  ),
                );
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use this drop-off'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm address'));
    await tester.pumpAndSettle();
    expect(result!.details, details);
    expect(result!.pin!.contactName, 'Alex');
    expect(
      result!.pin!.address,
      'Blk 14 Lot 9, Brgy. Holy Spirit, Quezon City (Landmark: Blue gate)',
    );
  });

  testWidgets('a pin without an address can be typed, and backing out of the '
      'confirmation keeps the pin', (tester) async {
    final originalMap = GoogleMapsFlutterPlatform.instance;
    GoogleMapsFlutterPlatform.instance = _OfflineMap();
    addTearDown(() => GoogleMapsFlutterPlatform.instance = originalMap);
    final geocoder = _DropoffGeocoder();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: LesbuyDropoffMap(
            initialCenter: const LatLng(14.72, 121.04),
            geocoder: geocoder,
          ),
        ),
      ),
    );
    const point = LatLng(14.73, 121.05);
    tester.widget<GoogleMap>(find.byType(GoogleMap)).onTap!(point);
    await tester.pump();
    final use = find.widgetWithText(FilledButton, 'Use this drop-off');
    expect(tester.widget<FilledButton>(use).onPressed, isNull);
    geocoder.replies[point]!.complete(null);
    await tester.pump();
    expect(find.textContaining('No address found'), findsOneWidget);

    await tester.ensureVisible(use);
    await tester.tap(use);
    await tester.pumpAndSettle();
    // Nothing known yet, so the sheet must not accept an empty address.
    await tester.ensureVisible(find.text('Confirm address'));
    await tester.tap(find.text('Confirm address'));
    await tester.pumpAndSettle();
    expect(find.byType(AddressDetailsSheet), findsOneWidget);

    Navigator.of(tester.element(find.byType(AddressDetailsSheet))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(LesbuyDropoffMap), findsOneWidget);
    expect(
      tester.widget<GoogleMap>(find.byType(GoogleMap)).markers.single.position,
      point,
    );
  });
}
