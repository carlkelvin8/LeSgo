import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/services/chat_websocket_service.dart';
import 'package:lezgo_rider/core/services/order_sync_controller.dart';
import 'package:lezgo_rider/core/utils/fallback_gate.dart';
import 'package:pusher_reverb_flutter/pusher_reverb_flutter.dart';

import 'support/fake_reverb.dart';

void main() {
  late FakeReverb server;
  late ChatWebSocketService socket;
  late OrderSyncController sync;
  late List<OrderChange> changes;

  setUp(() async {
    server = FakeReverb();
    await server.start();
    changes = [];
    // ignore: invalid_use_of_visible_for_testing_member
    ReverbClient.resetInstance();
    socket = ChatWebSocketService.withSources(
      loadConfig: () async => server.config,
      loadToken: () async => 'token',
      resyncDelay: const Duration(milliseconds: 100),
    );
    sync = OrderSyncController(
      socket: socket,
      onChange: changes.add,
      debounce: const Duration(milliseconds: 60),
      healthCheck: const Duration(milliseconds: 200),
    );
  });

  tearDown(() async {
    await sync.stop();
    // A no-op after stop; needed when a test drove the socket directly.
    await socket.disconnect();
    await server.stop();
  });

  Future<void> settle([int ms = 600]) =>
      Future<void>.delayed(Duration(milliseconds: ms));

  test('live means connected with every channel accepted', () async {
    server.refuseAuth = true;
    await socket.connect(userId: 7);
    await settle(200);
    expect(socket.isConnected, isTrue);
    expect(socket.isLive, isFalse);

    server.refuseAuth = false;
    await socket.refresh();
    await until(() => socket.isLive);

    await server.drop();
    await until(() => !socket.isLive);
    await until(() => socket.isLive);
  });

  test('a refused channel heals by itself and catches up', () async {
    server.refuseAuth = true;
    await sync.start(const RealtimeAccount(userId: 7, partnerId: 3));
    await settle(300);
    expect(socket.isLive, isFalse);

    server.refuseAuth = false;

    await until(() => socket.isLive);
    await until(() => changes.any((c) => c.everything));
  });

  test('a healthy connection is left alone', () async {
    await sync.start(const RealtimeAccount(userId: 7, partnerId: 3));
    await until(() => socket.isLive);
    final requests = server.authTokens.length;

    await settle();

    expect(server.authTokens.length, requests);
    expect(changes, isEmpty);
  });

  test('signing out while offline leaves no connection behind', () async {
    await socket.connect(userId: 7);
    await until(() => socket.isLive);
    await server.drop();
    await until(() => !socket.isConnected);

    await socket.disconnect();
    // The client's pending retry fires about two seconds after the drop.
    await settle(3000);

    expect(server.openSockets, 0);
  });

  test('only a real return from the background refetches', () async {
    await sync.start(const RealtimeAccount(userId: 7, partnerId: 3));
    await until(() => socket.isLive);

    await sync.resume();
    expect(changes, isEmpty);

    sync.pause();
    await sync.resume();
    expect(changes.where((c) => c.everything), hasLength(1));
  });

  test('in the background nothing is retried', () async {
    server.refuseAuth = true;
    await sync.start(const RealtimeAccount(userId: 7, partnerId: 3));
    await settle(100);
    sync.pause();
    final requests = server.authTokens.length;

    await settle();

    expect(server.authTokens.length, requests);
  });

  test('fallback polling thins out only while live updates work', () {
    var now = DateTime(2026);
    final gate = FallbackGate(
      whileLive: const Duration(seconds: 60),
      clock: () => now,
    );
    expect(gate.due(live: true), isTrue);
    now = now.add(const Duration(seconds: 10));
    expect(gate.due(live: true), isFalse);
    expect(gate.due(live: false), isTrue);
    now = now.add(const Duration(seconds: 59));
    expect(gate.due(live: true), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(gate.due(live: true), isTrue);
  });
}
