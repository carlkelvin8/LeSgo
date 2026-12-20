import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/services/chat_agent.dart';
import 'package:lesgo/core/services/gemini_customer_service.dart';
import 'package:lesgo/core/services/lesly/lesly_booking_bus.dart';
import 'package:lesgo/core/services/lesly/lesly_voice.dart';
import 'package:lesgo/core/services/lesly/lesly_wake_word.dart';
import 'package:lesgo/data/data_source/dto/support/support_dto.dart';
import 'package:lesgo/data/data_source/dto/wallet/wallet_dto.dart';
import 'package:lesgo/data/data_source/support_remote_datasource.dart';
import 'package:lesgo/data/data_source/wallet_remote_datasource.dart';
import 'package:lesgo/presentation/provider/lesly/lesly_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Wallet implements WalletRemoteDataSource {
  @override
  Future<List<WalletTransactionDto>> getMyTransactions({String? type}) async => [
    WalletTransactionDto.fromJson({
      'id': 1,
      'wallet_id': 1,
      'type': 'credit',
      'amount': 500,
      'description': 'LesPay top-up via PayMongo',
      'created_at': '2026-11-29 10:00:00',
    }),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Support implements SupportRemoteDataSource {
  final sent = <CreateTicketDto>[];

  @override
  Future<SupportTicketDto> createTicket(CreateTicketDto request, {List<String>? attachments}) async {
    sent.add(request);
    throw _Sent(); // The DTO shape is not under test; the call is.
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sent implements Exception {}

/// Records what Lesly says and lets the test feed what the customer says.
class _FakeVoice extends LeslyVoice {
  final said = <String>[];
  void Function(String words, {required bool isFinal})? _onWords;
  int listens = 0;

  @override
  bool get isAvailable => true;

  @override
  Future<bool> initialize({required bool filipino}) async => true;

  @override
  Future<void> listen({
    required void Function(String words, {required bool isFinal}) onWords,
    Duration listenFor = const Duration(seconds: 15),
    Duration pauseFor = const Duration(seconds: 3),
  }) async {
    listens++;
    _onWords = onWords;
  }

  void hear(String words) => _onWords?.call(words, isFinal: true);

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> speak(String text) async => said.add(text);

  @override
  Future<void> stopSpeaking() async {}
}

class _Agent extends GeminiCustomerService {
  _Agent(this.tools) : super(agent: ChatAgent(tools));
  final ChatAgentTools tools;
}

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('wake word', () {
    test('hears every way a recogniser spells Lesly', () {
      for (final heard in ['Lesly', 'Leslie', 'hey Lesley', 'Lessly', 'Hi Lesli', 'les lee']) {
        expect(LeslyWakeWord.heard(heard), isTrue, reason: heard);
      }
      for (final other in ['LesEat', 'lesson', 'less', 'I want LesBuy']) {
        expect(LeslyWakeWord.heard(other), isFalse, reason: other);
      }
    });

    test('keeps the request said in the same breath', () {
      expect(LeslyWakeWord.requestAfterWakeWord('Hey Leslie, book a ride'), 'book a ride');
      expect(LeslyWakeWord.requestAfterWakeWord('Lesly'), '');
      expect(LeslyWakeWord.requestAfterWakeWord('where is my order'), isNull);
    });

    test('understands yes, no and book now in English and Filipino', () {
      expect(LeslyConfirmWords.isYes('yes please'), isTrue);
      expect(LeslyConfirmWords.isYes('sige'), isTrue);
      expect(LeslyConfirmWords.isYes('oo'), isTrue);
      expect(LeslyConfirmWords.isNo('huwag na'), isTrue);
      expect(LeslyConfirmWords.isYes('no, not yet'), isFalse);
      expect(LeslyBookNow.matches('book now'), isTrue);
      expect(LeslyBookNow.matches('i-book na'), isTrue);
      expect(LeslyBookNow.matches('book a ride'), isFalse);
    });
  });

  group('agent tools', () {
    late LeslyBookingBus bus;
    setUp(() => bus = LeslyBookingBus.instance..current.value = null);

    test('"book now" presses Book on the open booking screen, and only then', () async {
      var booked = 0;
      final tools = ChatAgentTools(wallet: _Wallet(), bookingBus: bus);
      final agent = ChatAgent(tools);

      final none = await agent.handle('book now');
      expect(none!.actions, isEmpty, reason: 'no booking screen open');

      final target = LeslyBookingTarget(
        service: 'LesRide',
        book: () async => booked++,
        readiness: () => null,
      );
      bus.register(target);
      final reply = await agent.handle('Book now');
      expect(reply!.actions.single.autoRun, isTrue);
      await reply.actions.single.execute();
      expect(booked, 1);

      bus.unregister(target);
      expect(bus.active, isNull);
    });

    test('book now waits until the addresses are pinned', () async {
      bus.register(LeslyBookingTarget(
        service: 'LesGo delivery',
        book: () async => fail('must not book'),
        readiness: () => 'Pin your pickup and drop-off first, then say "book now".',
      ));
      final reply = await ChatAgent(ChatAgentTools(wallet: _Wallet(), bookingBus: bus)).handle('book now');
      expect(reply!.actions, isEmpty);
      expect(reply.text, contains('Pin your pickup'));
    });

    test('model tools: start_booking opens the screen, confirm_booking needs a screen', () async {
      final tools = ChatAgentTools(wallet: _Wallet(), bookingBus: bus);
      final started = await tools.execute('start_booking', {'service': 'ride'});
      expect(started['opened'], 'LesRide');
      expect(tools.takeSideEffects().links.single.label, 'Open LesRide');
      expect((await tools.execute('confirm_booking', {}))['error'], isNotNull);
    });

    test('LesPay transactions are read from the wallet', () async {
      final reply = await ChatAgent(ChatAgentTools(wallet: _Wallet(), bookingBus: bus))
          .handle('show my LesPay transactions');
      expect(reply!.text, contains('500'));
      expect(reply.links.single.label, 'Transactions');
    });

    test('a report is only sent after the customer confirms', () async {
      final support = _Support();
      final tools = ChatAgentTools(wallet: _Wallet(), support: support, bookingBus: bus);
      final result = await tools.execute('request_report', {
        'subject': 'Rider was rude',
        'description': 'The rider shouted at me on my last ride.',
        'category': 'driver_complaint',
      });
      expect(result['status'], 'awaiting_user_confirmation');
      expect(support.sent, isEmpty);
      final action = tools.takeSideEffects().actions.single;
      await expectLater(action.execute(), throwsA(isA<_Sent>()));
      expect(support.sent.single.category, 'driver_complaint');
    });
  });

  group('voice conversation', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      LeslyBookingBus.instance.current.value = null;
    });

    test('"Lesly" opens the panel, asks what to do, and takes the customer there', () async {
      final voice = _FakeVoice();
      final opened = <String>[];
      final controller = LeslyController(
        agent: _Agent(ChatAgentTools(wallet: _Wallet())),
        voice: voice,
        openRoute: opened.add,
      );
      addTearDown(controller.dispose);
      controller.setAllowed(true);

      await controller.activate();
      expect(controller.state.panelOpen, isTrue);
      expect(voice.said.single, contains('what would you like to do'));
      expect(controller.state.phase, LeslyPhase.listening);

      voice.hear('book a ride');
      await _settle();
      expect(opened, ['/lesride']);
      expect(voice.said.last, contains('book now'));
    });

    test('a request said with the name is handled without asking again', () async {
      final voice = _FakeVoice();
      final controller = LeslyController(
        agent: _Agent(ChatAgentTools(wallet: _Wallet())),
        voice: voice,
        openRoute: (_) {},
      );
      addTearDown(controller.dispose);

      await controller.activate(initialRequest: 'show my LesPay transactions');
      expect(voice.said.first, contains('LesPay transactions'));
    });

    test('actions wait for a spoken yes, and no leaves things alone', () async {
      final voice = _FakeVoice();
      final support = _Support();
      final tools = ChatAgentTools(wallet: _Wallet(), support: support);
      final controller = LeslyController(agent: _Agent(tools), voice: voice, openRoute: (_) {});
      addTearDown(controller.dispose);

      // Simulate the model having proposed a report.
      tools.requestReport(subject: 'Late order', description: 'My food is an hour late.');
      final action = tools.takeSideEffects().actions.single;
      controller.state = controller.state.copyWith(panelOpen: true, pending: [action]);

      await controller.handle('huwag na');
      expect(support.sent, isEmpty);
      expect(controller.state.pending, isEmpty);

      controller.state = controller.state.copyWith(pending: [action]);
      await controller.handle('yes go ahead');
      expect(support.sent, hasLength(1));
    });
  });
}
