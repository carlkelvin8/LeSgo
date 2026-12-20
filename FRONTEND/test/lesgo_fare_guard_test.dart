import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/core/di/local_storage_service.dart';
import 'package:lesgo/core/services/connectivity_service.dart';
import 'package:lesgo/core/utils/ph_address.dart';
import 'package:lesgo/data/data_source/dto/order/create_order_request_dto.dart';
import 'package:lesgo/data/data_source/dto/order/orders_response_dto.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo/data/data_source/voucher_remote_datasource.dart';
import 'package:lesgo/domain/models/location/location_address.dart';
import 'package:lesgo/domain/use_cases/login_usecase.dart';
import 'package:lesgo/domain/use_cases/logout_usecase.dart';
import 'package:lesgo/presentation/provider/auth/auth_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_provider.dart';
import 'package:lesgo/presentation/provider/main/lespay/lespay_provider.dart';
import 'package:lesgo/presentation/provider/main/profile/profile_provider.dart';
import 'package:lesgo/presentation/widgets/booking/lesgo/lesgo_details_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _pickup = LatLng(18.6069788, 121.0859342);
const _dropoff = LatLng(18.5832888, 121.137813);

const _fare = FareBreakdownResult(
  estimatedFare: 123.6,
  distanceKm: 11.8,
  estimatedDurationMinutes: 23.6,
  baseFare: 40,
  distanceFare: 83.6,
  serviceFee: 0,
  weightSurcharge: 0,
  total: 123.6,
);

DioException _apiError(int status, String message) {
  final options = RequestOptions(path: '/v1/orders/estimate');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response(
      requestOptions: options,
      statusCode: status,
      data: {'success': false, 'message': message},
    ),
  );
}

class _Orders implements OrderRemoteDataSource {
  Object? failure;
  int quotes = 0;
  double? lastWeight;
  CreateOrderRequestDto? submitted;

  @override
  Future<FareBreakdownResult?> getFareBreakdownFull({
    required int serviceId,
    required int estimatedDistanceM,
    required double pickupLat,
    required double pickupLng,
    required double dropoffLat,
    required double dropoffLng,
    double? orderValue,
    double? estimatedWeightKg,
    String? vehicleType,
  }) async {
    quotes++;
    lastWeight = estimatedWeightKg;
    if (failure != null) throw failure!;
    return _fare;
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

/// A map lookup that only knows the street, as Google usually does.
class _Geocoder extends GeocodingPlatform {
  @override
  Future<List<Placemark>> placemarkFromCoordinates(
    double latitude,
    double longitude,
  ) async => const [Placemark(street: 'Map street', locality: 'Claveria')];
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Orders orders;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    orders = _Orders();
    getIt.registerSingleton<OrderRemoteDataSource>(orders);
    getIt.registerSingleton<VoucherRemoteDataSource>(_Vouchers());
    getIt.registerSingleton<ConnectivityService>(_Online());
    container = ProviderContainer(
      overrides: [
        profileProvider.overrideWith((_) => _Profile()),
        authProvider.overrideWith(
          (_) => AuthNotifier(_Login(), _Logout(), _Storage()),
        ),
        lespayProvider.overrideWith((_) => _Wallet()),
      ],
    );
  });
  tearDown(() async {
    container.dispose();
    await getIt.reset();
  });

  Future<void> setEndpoints() async {
    final n = container.read(lesgoLocationProvider.notifier);
    await n.updatePickupWithAddress(
      _pickup,
      'LGY Pharmacy, Semana Street, Claveria, Cagayan, Philippines',
      {},
    );
    await n.updateDestinationWithAddress(
      _dropoff,
      'Hall, Barangay Buenavista, Claveria, Cagayan, Philippines',
      {},
    );
  }

  Future<BuildContext> pumpHost(WidgetTester tester) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: Text('host'))),
      ),
    );
    return tester.element(find.text('host'));
  }

  Future<void> book(WidgetTester tester, BuildContext context) async {
    final done = container.read(lesgoProvider.notifier).handleBook(context);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await done;
    await tester.pump();
  }

  testWidgets('booking stops and says why when the fare is unavailable', (
    tester,
  ) async {
    final context = await pumpHost(tester);
    final lesgo = container.read(lesgoProvider.notifier);
    await setEndpoints();
    orders.failure = _apiError(422, 'This service is currently unavailable.');
    await lesgo.fetchFareEstimate();
    expect(
      container.read(lesgoProvider).fareError,
      'This service is currently unavailable.',
    );
    await book(tester, context);
    expect(orders.submitted, isNull);
    expect(
      find.textContaining('This service is currently unavailable.'),
      findsOneWidget,
    );
    expect(container.read(lesgoProvider).isBooking, isFalse);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('a fare that only arrives while booking is shown first', (
    tester,
  ) async {
    final context = await pumpHost(tester);
    container.read(lesgoProvider);
    await setEndpoints();
    await book(tester, context);
    expect(orders.submitted, isNull);
    expect(container.read(lesgoProvider).fareEstimate, isNotNull);
    await book(tester, context);
    expect(orders.submitted, isNotNull);
    expect(orders.submitted!.pickup.lat, _pickup.latitude);
    expect(orders.submitted!.dropoff.lat, _dropoff.latitude);
    await tester.pump(const Duration(seconds: 10));
  });

  test('moving an endpoint drops the old fare', () async {
    final lesgo = container.read(lesgoProvider.notifier);
    await setEndpoints();
    await lesgo.fetchFareEstimate();
    expect(container.read(lesgoProvider).fareEstimate, isNotNull);
    await container
        .read(lesgoLocationProvider.notifier)
        .updateDestination(const LatLng(18.59, 121.2));
    expect(container.read(lesgoProvider).fareEstimate, isNull);
  });

  testWidgets('changing the weight drops the old fare until it is requoted', (
    tester,
  ) async {
    final lesgo = container.read(lesgoProvider.notifier);
    await setEndpoints();
    await lesgo.fetchFareEstimate();
    lesgo.setItemWeight('3 kg');
    expect(container.read(lesgoProvider).fareEstimate, isNull);
    expect(container.read(lesgoProvider).isLoadingFare, isTrue);
    await tester.pump(const Duration(seconds: 1));
    expect(orders.lastWeight, 3);
    expect(container.read(lesgoProvider).fareEstimate, isNotNull);
    lesgo.setItemWeight('900');
    expect(container.read(lesgoProvider).fareEstimate, isNull);
    expect(container.read(lesgoProvider).isLoadingFare, isFalse);
  });

  testWidgets('confirming a location keeps the confirmed details', (
    tester,
  ) async {
    const details = PhAddress(
      street: 'Semana Street',
      barangay: 'Centro 3',
      city: 'Claveria',
      province: 'Cagayan',
      landmark: 'Market gate',
    );
    final previous = GeocodingPlatform.instance;
    GeocodingPlatform.instance = _Geocoder();
    addTearDown(() {
      if (previous != null) GeocodingPlatform.instance = previous;
    });
    final lesgo = container.read(lesgoProvider.notifier);
    await setEndpoints();
    lesgo.openPickupSelection();
    container.read(lesgoLocationProvider.notifier).setSelectedLocation(_pickup);
    container
        .read(lesgoLocationProvider.notifier)
        .setAddressDetails(destination: false, details: details);
    await lesgo.confirmSelection();
    expect(
      container.read(lesgoLocationProvider).pickupAddress!.details,
      details,
    );

    final ride = container.read(lesrideLocationProvider.notifier);
    await ride.updatePickupWithAddress(_pickup, 'X, Claveria, Cagayan', {});
    container.read(lesrideProvider.notifier).openPickupSelection();
    ride.setSelectedLocation(_pickup);
    ride.setAddressDetails(destination: false, details: details);
    await container.read(lesrideProvider.notifier).confirmSelection();
    expect(
      container.read(lesrideLocationProvider).pickupAddress!.details,
      details,
    );
    await tester.pump();
  });

  test('a slow lookup for an older pin cannot replace the newer pin', () async {
    final n = container.read(lesgoLocationProvider.notifier);
    final older = n.updateDestination(const LatLng(18.5, 121.1));
    await n.updateDestinationWithAddress(
      _dropoff,
      'Hall, National Road, Claveria, Cagayan',
      {},
    );
    await older;
    expect(container.read(lesgoLocationProvider).destinationLocation, _dropoff);
  });

  testWidgets('two places in one town have different summaries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(900, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    LocationAddress at(String street, String barangay) =>
        LocationAddress.fromPh(
          PhAddress(
            street: street,
            barangay: barangay,
            city: 'Claveria',
            province: 'Cagayan',
          ),
        );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: LesgoDetailsPanel(
              locationState: LesgoLocationState(
                pickupLocation: _pickup,
                destinationLocation: _dropoff,
                pickupAddress: at('Semana Street', 'Centro 3'),
                destinationAddress: at('', 'Buenavista'),
              ),
              onChangeCurrent: () {},
              onChangeDestination: () {},
              paymentMethod: 'cash',
              onPaymentChanged: (_) {},
              onBook: () {},
              isBooking: false,
              itemLocationController: TextEditingController(),
              itemWeightController: TextEditingController(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      find.text('Semana Street, Brgy. Centro 3, Claveria, Cagayan'),
      findsOneWidget,
    );
    expect(find.text('Brgy. Buenavista, Claveria, Cagayan'), findsOneWidget);
  });
}
