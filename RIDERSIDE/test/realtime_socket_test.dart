import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/services/chat_websocket_service.dart';
import 'package:pusher_reverb_flutter/pusher_reverb_flutter.dart';

import 'support/fake_reverb.dart';

void main() {
  late FakeReverb server;
  late ChatWebSocketService socket;
  late String token;
  late List<(String, Map<String, dynamic>)> events;

  setUp(() async {
    server = FakeReverb();
    await server.start();
    token = 'first';
    events = [];
    // ignore: invalid_use_of_visible_for_testing_member
    ReverbClient.resetInstance();
    socket = ChatWebSocketService.withSources(
      loadConfig: () async => server.config,
      loadToken: () async => token,
      resyncDelay: const Duration(milliseconds: 100),
    )..addHandler((name, payload) => events.add((name, payload)));
  });

  tearDown(() async {
    await socket.disconnect();
    await server.stop();
  });

  test('the first connection joins the user channel', () async {
    expect(await socket.connect(userId: 7), isTrue);

    await until(() => server.subscribed.contains('private-user.7'));
    expect(server.authTokens.single, 'Bearer first');
  });

  test('an order event arrives as data the app can read', () async {
    await socket.connect(userId: 7);
    await until(() => server.subscribed.isNotEmpty);

    server.push('private-user.7', 'order.status.updated', {
      'order_id': 5,
      'new_status': 'accepted',
      'status_version': 10,
    });

    await until(() => events.isNotEmpty);
    expect(events.single.$1, 'order.status.updated');
    expect(events.single.$2['order_id'], 5);
    expect(events.single.$2['new_status'], 'accepted');
  });

  test('duplicate and outdated order events are dropped', () async {
    await socket.connect(userId: 7);
    await socket.subscribe('private-orders.partner.3');
    await until(() => server.subscribed.length == 2);

    Map<String, dynamic> update(String status, int version) => {
      'order_id': 5,
      'new_status': status,
      'status_version': version,
    };
    server.push('private-user.7', 'order.status.updated', update('picked_up', 20));
    server.push('private-orders.partner.3', 'order.status.updated', update('picked_up', 20));
    server.push('private-user.7', 'order.status.updated', update('accepted', 10));
    server.push('private-user.7', 'order.status.updated', update('completed', 30));

    await until(() => events.any((e) => e.$2['new_status'] == 'completed'));
    expect(events.map((e) => e.$2['new_status']), ['picked_up', 'completed']);
  });

  test('a channel requested before the connection is joined once it is up', () async {
    await socket.subscribe('private-drivers.nearby');
    await socket.connect(userId: 7);

    await until(() => server.subscribed.length == 2);
    expect(server.subscribed.toSet(), {'private-user.7', 'private-drivers.nearby'});
  });

  test('after a drop it reconnects, rejoins and asks the app to resync', () async {
    var resyncs = 0;
    socket.addResyncListener(() => resyncs++);
    await socket.connect(userId: 7);
    await socket.subscribe('private-order.5');
    await until(() => server.subscribed.length == 2);
    expect(resyncs, 0);
    token = 'refreshed';

    await server.drop();

    await until(() => server.subscribed.length == 4);
    await until(() => resyncs == 1);
    expect(socket.isConnected, isTrue);
    expect(server.authTokens.last, 'Bearer refreshed');

    server.push('private-order.5', 'order.status.updated', {
      'order_id': 5,
      'new_status': 'picked_up',
      'status_version': 40,
    });
    await until(() => events.isNotEmpty);
    expect(events, hasLength(1), reason: 'no duplicate listeners after rejoin');
  });

  test('a channel stays joined while anything still needs it', () async {
    await socket.connect(userId: 7);
    await socket.subscribe('private-order.5');
    await socket.subscribe('private-order.5');
    await until(() => server.subscribed.length == 2);

    await socket.unsubscribe('private-order.5');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.unsubscribed, isEmpty);

    await socket.unsubscribe('private-order.5');
    await until(() => server.unsubscribed.contains('private-order.5'));
  });

  test('a refused channel is retried when the app refreshes', () async {
    server.refuseAuth = true;
    await socket.connect(userId: 7);
    await until(() => server.authTokens.isNotEmpty);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(server.subscribed, isEmpty);

    server.refuseAuth = false;
    await socket.refresh();

    await until(() => server.subscribed.contains('private-user.7'));
  });

  test('signing out leaves nothing behind for the next account', () async {
    await socket.connect(userId: 7);
    await socket.subscribe('private-order.5');
    await until(() => server.subscribed.length == 2);

    await socket.disconnect();
    expect(socket.isConnected, isFalse);
    server.subscribed.clear();

    await socket.connect(userId: 8);
    await until(() => server.subscribed.contains('private-user.8'));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(server.subscribed, ['private-user.8']);
  });
}
