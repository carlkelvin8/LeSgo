import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/services/chat_agent.dart';
import 'package:lesgo/core/services/gemini_customer_service.dart';
import 'package:lesgo/core/services/lesly/lesly_booking_bus.dart';
import 'package:lesgo/core/services/lesly/lesly_voice.dart';
import 'package:lesgo/presentation/provider/lesly/lesly_controller.dart';
import 'package:lesgo/presentation/provider/main/support/customer_service_chat_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Voice extends LeslyVoice {
  final said = <String>[];

  @override
  bool get isAvailable => true;

  @override
  Future<bool> initialize({required bool filipino}) async => true;

  @override
  Future<void> listen({
    required void Function(String words, {required bool isFinal}) onWords,
    Duration listenFor = const Duration(seconds: 15),
    Duration pauseFor = const Duration(seconds: 3),
  }) async {}

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> speak(String text) async => said.add(text);

  @override
  Future<void> stopSpeaking() async {}
}

LeslyController _controller(_Voice voice, {void Function()? onOrdersChanged}) {
  final controller = LeslyController(
    onOrdersChanged: onOrdersChanged,
    agent: GeminiCustomerService(
      agent: ChatAgent(ChatAgentTools(bookingBus: LeslyBookingBus.instance)),
    ),
    voice: voice,
    openRoute: (_) {},
  );
  addTearDown(controller.dispose);
  return controller;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final bus = LeslyBookingBus.instance;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    bus.current.value = null;
  });

  ChatAgent agent() => ChatAgent(ChatAgentTools(bookingBus: bus));

  group('a screen that asks for a final tap', () {
    setUp(
      () => bus.register(
        LeslyBookingTarget(
          service: 'LesRide',
          book: () async {},
          confirmOnScreen: true,
        ),
      ),
    );

    test('Lesly says the customer still has to tap Book', () async {
      final reply = await agent().handle('book now');
      expect(reply!.text, contains('Tap Book'));
      expect(reply.text, isNot(contains('Booking it now')));
      expect(reply.actions.single.confirmOnScreen, isTrue);
    });

    test('in Filipino too', () async {
      final reply = await agent().handle('i-book mo na');
      expect(reply!.text, contains('I-tap ang Book'));
    });

    test('afterwards she does not claim it was booked', () async {
      final reply = await agent().handle('book now');
      final done = await reply!.actions.single.execute();
      expect(done, isNot(contains('Booking your')));
    });
  });

  test('a screen that books straight away keeps "Booking it now."', () async {
    bus.register(LeslyBookingTarget(service: 'LesGo delivery', book: () async {}));
    final reply = await agent().handle('book now');
    expect(reply!.text, 'Booking it now.');
    expect(reply.actions.single.confirmOnScreen, isFalse);
  });

  group('the voice panel', () {
    test('gets out of the way of the summary the customer must tap', () async {
      final summary = Completer<void>(); // stays open until the customer taps
      var opened = false;
      final voice = _Voice();
      final controller = _controller(voice);
      bus.register(
        LeslyBookingTarget(
          service: 'LesRide',
          book: () {
            opened = true;
            return summary.future;
          },
          confirmOnScreen: true,
        ),
      );
      await controller.activate();

      await controller.handle('book now').timeout(const Duration(seconds: 2));

      expect(opened, isTrue);
      expect(controller.state.panelOpen, isFalse);
      expect(voice.said.last, contains('Tap Book'));
      summary.complete();
    });

    test('stays open while a direct booking runs', () async {
      var booked = 0;
      final controller = _controller(_Voice());
      bus.register(
        LeslyBookingTarget(service: 'LesGo delivery', book: () async => booked++),
      );
      await controller.activate();

      await controller.handle('book now');

      expect(booked, 1);
      expect(controller.state.panelOpen, isTrue);
    });
  });

  group('the Home order banner', () {
    AgentAction action(AgentActionKind kind, {bool fails = false}) => AgentAction(
      id: kind.name,
      kind: kind,
      label: 'Yes',
      detail: 'Do it?',
      run: () async => fails ? throw Exception('Cancel failed') : 'Done.',
    );

    Future<int> refreshesAfterYes(AgentAction pending) async {
      var refreshes = 0;
      final controller = _controller(_Voice(), onOrdersChanged: () => refreshes++);
      controller.state = controller.state.copyWith(panelOpen: true, pending: [pending]);
      await controller.handle('yes');
      return refreshes;
    }

    test('is refreshed after Lesly cancels or reorders', () async {
      expect(await refreshesAfterYes(action(AgentActionKind.cancelOrder)), 1);
      expect(await refreshesAfterYes(action(AgentActionKind.reorder)), 1);
    });

    test('is left alone when the cancel failed or nothing about orders changed', () async {
      expect(await refreshesAfterYes(action(AgentActionKind.cancelOrder, fails: true)), 0);
      expect(await refreshesAfterYes(action(AgentActionKind.report)), 0);
    });
  });

  test('the Home banner is also refreshed after a cancel from the Lesly chat', () async {
    var refreshes = 0;
    final chat = CustomerServiceChatNotifier(
      GeminiCustomerService(agent: ChatAgent(ChatAgentTools(bookingBus: bus))),
      onOrdersChanged: () => refreshes++,
    );
    addTearDown(chat.dispose);

    await chat.runAction(
      'm1',
      AgentAction(
        id: 'cancel-7',
        kind: AgentActionKind.cancelOrder,
        label: 'Yes',
        detail: 'Cancel?',
        run: () async => 'Done.',
      ),
    );

    expect(refreshes, 1);
  });
}
