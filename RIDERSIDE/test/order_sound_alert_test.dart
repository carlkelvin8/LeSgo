import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/services/merchant_order_alert_service.dart';
import 'package:lezgo_rider/core/services/order_sound_alert_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records what the alarm did instead of making noise.
class _FakePlayer implements OrderAlarmPlayer {
  int prepares = 0;
  final starts = <({String asset, double volume, bool loop})>[];
  int stops = 0;
  bool playing = false;
  bool failStart = false;

  @override
  Future<void> prepare() async => prepares++;

  @override
  Future<void> start({required String asset, required double volume, required bool loop}) async {
    // A real start takes a moment (loading the asset).
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (failStart) throw StateError('no audio device');
    starts.add((asset: asset, volume: volume, loop: loop));
    playing = true;
  }

  @override
  Future<void> stop() async {
    stops++;
    playing = false;
  }

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakePlayer player;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    player = _FakePlayer();
    OrderSoundAlertService.createPlayer = () => player;
    OrderSoundAlertService.resetForTest();
  });

  tearDown(() => OrderSoundAlertService().dispose());

  test('a new booking rings at full volume, looping, with nothing set up beforehand', () async {
    await OrderSoundAlertService().playOrderAlert();

    expect(player.prepares, 1, reason: 'audio session set up as a ringtone, not left on the default');
    expect(player.starts.single.asset, 'assets/sounds/order_bell.wav');
    expect(player.starts.single.volume, 1.0);
    expect(player.starts.single.loop, isTrue);
    expect(OrderSoundAlertService().isLooping, isTrue);
  });

  test('push and order polling alerting at the same moment ring once and keep ringing', () async {
    final service = OrderSoundAlertService();
    await Future.wait([
      service.playOrderAlert(),
      service.playOrderAlert(),
      service.playOrderAlert(),
    ]);

    expect(player.prepares, 1, reason: 'set up once, not once per caller');
    expect(player.starts, hasLength(1));
    expect(player.playing, isTrue, reason: 'a second alert must not cut off the first');
  });

  test('acknowledging stops it, and the next booking rings again', () async {
    final service = OrderSoundAlertService();
    await service.playOrderAlert();
    await service.acknowledgeOrderAlert();
    expect(player.playing, isFalse);
    expect(service.isLooping, isFalse);

    await service.playOrderAlert();
    expect(player.starts, hasLength(2));
    expect(player.playing, isTrue);
  });

  test('a merchant who turned the sound off gets no ringing', () async {
    SharedPreferences.setMockInitialValues({'order_sound_enabled': false});
    await OrderSoundAlertService().playOrderAlert();
    expect(player.starts, isEmpty);
  });

  test('the saved sound and volume are used', () async {
    SharedPreferences.setMockInitialValues({
      'order_sound_selected': 'chime',
      'order_sound_volume': 0.4,
    });
    await OrderSoundAlertService().playOrderAlert();
    expect(player.starts.single.asset, 'assets/sounds/order_chime.wav');
    expect(player.starts.single.volume, 0.4);
  });

  test('a failed start is reported to the caller and does not block later alerts', () async {
    final service = OrderSoundAlertService();
    player.failStart = true;
    await expectLater(service.playOrderAlert(), throwsStateError);
    expect(service.isLooping, isFalse);

    player.failStart = false;
    await service.playOrderAlert();
    expect(player.playing, isTrue);
  });

  test('the first merchant order after app start rings (sound setting not loaded yet)', () async {
    // Nothing has touched the service: this used to read the settings
    // provider's initial "off" and skip the sound.
    final started = Stopwatch()..start();
    await MerchantOrderAlertService.alertNewOrder(orderRef: '#101');
    expect(started.elapsedMilliseconds, lessThan(1000),
        reason: 'returns without waiting for the looping alarm to end');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(player.starts, hasLength(1));
    expect(player.playing, isTrue);
  });

  test('stopping before anything ever played does nothing and does not throw', () async {
    await OrderSoundAlertService().acknowledgeOrderAlert();
    expect(player.prepares, 0);
    expect(player.stops, 0);
  });

  test('notifications turned off for the app: the alarm still rings', () async {
    final original = MerchantOrderAlertService.showBanner;
    addTearDown(() => MerchantOrderAlertService.showBanner = original);
    MerchantOrderAlertService.showBanner = ({required title, required body, payload}) async =>
        throw StateError('Repository could not save notification. Source is not authorized.');

    await expectLater(MerchantOrderAlertService.alertNewOrder(orderRef: '#102'), throwsStateError);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(player.playing, isTrue, reason: 'the alarm starts before, and regardless of, the banner');
  });
}
