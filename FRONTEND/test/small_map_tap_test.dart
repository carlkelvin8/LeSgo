import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';
import 'package:lesgo/data/data_source/voucher_remote_datasource.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesgo_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_location_provider.dart';
import 'package:lesgo/presentation/provider/main/booking/lesride_provider.dart';

class _Orders implements OrderRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Vouchers implements VoucherRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The booking screen says "tap on map to select destination".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const tapped = LatLng(18.53, 121.01);
  late ProviderContainer container;
  setUp(() {
    getIt.registerSingleton<OrderRemoteDataSource>(_Orders());
    getIt.registerSingleton<VoucherRemoteDataSource>(_Vouchers());
    container = ProviderContainer();
  });
  tearDown(() async {
    container.dispose();
    await getIt.reset();
  });

  test('LesGo: tapping the small map opens the destination picker', () async {
    container.listen(lesgoProvider, (_, _) {});
    await container.read(lesgoProvider.notifier).onMapTap(tapped);

    expect(container.read(lesgoProvider).isFullscreen, isTrue);
    expect(container.read(lesgoProvider).selectingDestination, isTrue);
    expect(container.read(lesgoLocationProvider).destinationLocation, isNull);
  });

  test('LesRide: tapping the small map opens the destination picker', () async {
    container.listen(lesrideProvider, (_, _) {});
    await container.read(lesrideProvider.notifier).onMapTap(tapped);

    expect(container.read(lesrideProvider).isFullscreen, isTrue);
    expect(container.read(lesrideProvider).selectingDestination, isTrue);
    expect(container.read(lesrideLocationProvider).destinationLocation, isNull);
  });
}
