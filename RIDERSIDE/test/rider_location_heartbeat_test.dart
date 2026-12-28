import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:lezgo_rider/core/di/injection.dart';
import 'package:lezgo_rider/core/network/dio_client.dart';
import 'package:lezgo_rider/presentation/provider/auth/rider_auth_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/riderside/rider_duty_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/riderside/rider_location_provider.dart';

class _Client implements DioClient {
  _Client(this.dio);
  @override
  final Dio dio;
  @override
  void initialize() {}
}

class _Auth extends RiderAuthNotifier {
  _Auth() {
    state = RiderAuthState(
      isLoggedIn: true,
      user: RiderUser(
        id: 7,
        name: 'Rider',
        email: 'rider@example.test',
        role: 'driver',
        driverProfileId: 10,
      ),
    );
  }
}

class _Duty extends StateNotifier<bool> implements RiderDutyNotifier {
  _Duty() : super(true);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// A phone lying still: it knows where it is, but never reports movement.
class _StillGps extends GeolocatorPlatform {
  final filters = <int>[];
  int cancelled = 0;
  bool hasFix = true;

  @override
  Future<Position> getCurrentPosition({
    LocationSettings? locationSettings,
  }) async {
    if (!hasFix) throw const LocationServiceDisabledException();
    return Position(
      latitude: 18.5,
      longitude: 121,
      timestamp: DateTime(2026),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );
  }

  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) {
    filters.add(locationSettings!.distanceFilter);
    return StreamController<Position>(onCancel: () async => cancelled++).stream;
  }
}

/// Awaits [work] while the test clock moves; a plain await would hang.
Future<void> _run(WidgetTester tester, Future<void> work) async {
  var done = false;
  unawaited(work.whenComplete(() => done = true));
  for (var i = 0; i < 50 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 1));
  }
  expect(done, isTrue, reason: 'did not finish');
}

/// The server offers bookings only to riders heard from in the last 5 minutes.
void main() {
  late _StillGps gps;
  late List<Map<dynamic, dynamic>> sent;
  late ProviderContainer container;

  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (call) async => 1, // granted
        );
    GeolocatorPlatform.instance = gps = _StillGps();
    sent = [];
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) {
            sent.add(request.data as Map);
            handler.resolve(
              Response(requestOptions: request, statusCode: 201, data: {}),
            );
          },
        ),
      );
    getIt.registerSingleton<DioClient>(_Client(dio));
    container = ProviderContainer(
      overrides: [
        riderAuthProvider.overrideWith((ref) => _Auth()),
        riderDutyProvider.overrideWith((ref) => _Duty()),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await getIt.reset();
  });

  testWidgets('a rider waiting in one spot keeps reporting to the server', (
    tester,
  ) async {
    final location = container.read(riderLocationProvider.notifier);
    await _run(tester, location.startTracking());
    expect(sent, hasLength(1));

    for (var minute = 0; minute < 10; minute += 4) {
      final before = sent.length;
      await tester.pump(const Duration(minutes: 4));
      expect(sent.length, greaterThan(before), reason: 'silent for 4 minutes');
    }
    expect(sent.last['status'], 'online');

    await _run(tester, location.stopTracking());
    final afterStop = sent.length;
    expect(sent.last['status'], 'offline');
    await tester.pump(const Duration(minutes: 10));
    expect(sent, hasLength(afterStop), reason: 'off duty means silent');
  });

  testWidgets('without a GPS fix it stays silent, then resumes', (
    tester,
  ) async {
    final location = container.read(riderLocationProvider.notifier);
    await _run(tester, location.startTracking());
    gps.hasFix = false;
    await tester.pump(const Duration(minutes: 4));
    expect(sent, hasLength(1), reason: 'never repeat an old place as current');

    gps.hasFix = true;
    await tester.pump(const Duration(minutes: 4));
    expect(sent.length, greaterThan(1));
    await _run(tester, location.stopTracking());
  });

  testWidgets('a booking switches tracking to trip precision and back', (
    tester,
  ) async {
    final location = container.read(riderLocationProvider.notifier);
    await _run(tester, location.startTracking());
    location.setActiveOrderId(32);
    await tester.pump();
    location.setActiveOrderId(32);
    await tester.pump();
    location.setActiveOrderId(null);
    await tester.pump();

    expect(gps.filters, [20, 5, 20]);
    expect(gps.cancelled, 2, reason: 'only one stream may stay open');
    await _run(tester, location.stopTracking());
  });
}
