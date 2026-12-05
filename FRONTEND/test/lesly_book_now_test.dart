import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/services/chat_agent.dart';
import 'package:lesgo/core/services/lesly/lesly_booking_bus.dart';

void main() {
  final bus = LeslyBookingBus.instance;
  setUp(() => bus.current.value = null);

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
}
