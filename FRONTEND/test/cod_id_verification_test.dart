import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/di/injection.dart';
import 'package:lesgo/core/state/user_session_epoch.dart';
import 'package:lesgo/core/utils/app_localization.dart';
import 'package:lesgo/core/utils/booking_checkout_payment.dart';
import 'package:lesgo/core/utils/cod_eligibility.dart';
import 'package:lesgo/data/data_source/document_remote_datasource.dart';
import 'package:lesgo/presentation/provider/main/documents/cod_eligibility_provider.dart';
import 'package:lesgo/presentation/provider/main/lespay/lespay_provider.dart';
import 'package:lesgo/presentation/widgets/payment/booking_payment_method_section.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Documents implements DocumentRemoteDataSource {
  Map<String, dynamic> status = {};
  bool offline = false;
  int calls = 0;

  void set(String identity, {required bool cod}) =>
      status = {'identity_status': identity, 'cod_available': cod};

  @override
  Future<DocumentVerificationStatusDto> getVerificationStatus() async {
    calls++;
    if (offline) throw StateError('offline');
    return DocumentVerificationStatusDto.fromJson(status);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Wallet extends LespayNotifier {
  @override
  Future<void> loadWallet() async =>
      state = state.copyWith(balance: 500, walletLoaded: true);
}

class _Checkout extends ConsumerStatefulWidget {
  const _Checkout({super.key, this.initial = 'cash'});
  final String initial;
  @override
  ConsumerState<_Checkout> createState() => _CheckoutState();
}

class _CheckoutState extends ConsumerState<_Checkout> {
  late String method = widget.initial;
  bool? allowed;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SingleChildScrollView(
      child: Column(
        children: [
          Text('selected:$method'),
          BookingPaymentMethodSection(
            selectedMethod: method,
            onMethodChanged: (m) => setState(() => method = m),
            minimumAmount: 100,
          ),
          TextButton(
            onPressed: () async {
              final result = await ensurePaymentMethodAllowed(
                ref,
                paymentMethod: 'cash',
                context: context,
              );
              setState(() => allowed = result);
            },
            child: const Text('submit cash'),
          ),
          Text('allowed:$allowed'),
        ],
      ),
    ),
  );
}

void main() {
  late _Documents documents;
  late ProviderContainer container;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    documents = _Documents();
    getIt.registerSingleton<DocumentRemoteDataSource>(documents);
    container = ProviderContainer(
      overrides: [lespayProvider.overrideWith((ref) => _Wallet())],
    );
  });

  tearDown(() async {
    container.dispose();
    await getIt.reset();
  });

  Future<void> open(
    WidgetTester tester, {
    String initial = 'cash',
    Key? key,
    ThemeData? theme,
  }) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme,
          home: _Checkout(key: key, initial: initial),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> dismiss(WidgetTester tester) async {
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
  }

  Future<void> tapCash(WidgetTester tester) async {
    final cash = find.byKey(const Key('payment-option-cash'));
    await tester.ensureVisible(cash);
    await tester.tap(cash);
    await tester.pumpAndSettle();
  }

  group('server answer', () {
    test('a server without the fields leaves cash available', () {
      final cod = CodEligibility.fromStatus(
        DocumentVerificationStatusDto.fromJson({'overall_status': 'pending'}),
      );
      expect(cod.isLocked, isFalse);
    });

    test('each locked state asks for LesPay in both languages', () {
      for (final identity in [
        'pending',
        'rejected',
        'expired',
        'not_submitted',
      ]) {
        final cod = CodEligibility.fromStatus(
          DocumentVerificationStatusDto.fromJson({
            'identity_status': identity,
            'cod_available': false,
          }),
        );
        expect(cod.isLocked, isTrue, reason: identity);
        expect(cod.canSubmitId, identity != 'pending', reason: identity);
        expect(cod.message(filipino: false), contains('pay with LesPay'));
        expect(cod.message(filipino: true), contains('LesPay'));
      }
    });
  });

  testWidgets('pending ID: cash disabled, LesPay selected, prompt shown', (
    tester,
  ) async {
    documents.set('pending', cod: false);
    await open(tester);

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining(
          'While waiting for ID verification, you can pay with LesPay.',
        ),
      ),
      findsOneWidget,
    );
    expect(find.text('Resubmit ID'), findsNothing);
    expect(find.text('Verify ID'), findsNothing);

    await dismiss(tester);
    expect(find.text('selected:wallet'), findsOneWidget);
    expect(find.byKey(const Key('cod-advisory-notice')), findsOneWidget);
    expect(
      find.text('Unavailable while your ID is under review'),
      findsOneWidget,
    );
  });

  testWidgets('tapping locked cash or its radio never selects it', (
    tester,
  ) async {
    documents.set('pending', cod: false);
    await open(tester);
    await dismiss(tester);

    await tapCash(tester);
    expect(find.byType(AlertDialog), findsOneWidget);
    await dismiss(tester);

    await tester.tap(
      find.byWidgetPredicate((w) => w is Radio<String> && w.value == 'cash'),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    if (find.byType(AlertDialog).evaluate().isNotEmpty) await dismiss(tester);

    expect(find.text('selected:wallet'), findsOneWidget);
  });

  testWidgets('the prompt does not reopen on the next booking screen', (
    tester,
  ) async {
    documents.set('pending', cod: false);
    await open(tester, key: const ValueKey(1));
    await dismiss(tester);

    await open(tester, key: const ValueKey(2));

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('selected:wallet'), findsOneWidget);
    expect(find.byKey(const Key('cod-advisory-notice')), findsOneWidget);
  });

  testWidgets('no ID yet: the customer is offered verification', (
    tester,
  ) async {
    documents.set('not_submitted', cod: false);
    await open(tester);

    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Verify ID'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('an online payment choice is left alone', (tester) async {
    documents.set('pending', cod: false);
    await open(tester, initial: 'xendit');
    await dismiss(tester);

    expect(find.text('selected:xendit'), findsOneWidget);
  });

  testWidgets('verified customers keep cash with no prompt', (tester) async {
    documents.set('verified', cod: true);
    await open(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byKey(const Key('cod-advisory-notice')), findsNothing);
    expect(find.text('selected:cash'), findsOneWidget);
  });

  testWidgets('an unreachable server does not lock the screen', (tester) async {
    documents.offline = true;
    await open(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('selected:cash'), findsOneWidget);
  });

  testWidgets('approval is picked up when locked cash is tapped', (
    tester,
  ) async {
    documents.set('pending', cod: false);
    await open(tester);
    await dismiss(tester);

    documents.set('verified', cod: true);
    await tapCash(tester);

    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('selected:cash'), findsOneWidget);
    expect(find.byKey(const Key('cod-advisory-notice')), findsNothing);
  });

  testWidgets('a cash submit is stopped with the advisory', (tester) async {
    documents.set('verified', cod: true);
    await open(tester);

    // Verification lapsed after the screen opened.
    documents.set('expired', cod: false);
    await tester.tap(find.text('submit cash'));
    await tester.pumpAndSettle();
    expect(find.text('Your ID has expired'), findsWidgets);
    await dismiss(tester);

    expect(find.text('allowed:false'), findsOneWidget);
    expect(find.text('selected:wallet'), findsOneWidget);
  });

  testWidgets('a verified cash submit goes through', (tester) async {
    documents.set('verified', cod: true);
    await open(tester);
    await tester.tap(find.text('submit cash'));
    await tester.pumpAndSettle();

    expect(find.text('allowed:true'), findsOneWidget);
  });

  testWidgets('another account never inherits the lock', (tester) async {
    documents.set('pending', cod: false);
    await open(tester);
    await dismiss(tester);

    documents.offline = true;
    container.read(userSessionEpochProvider.notifier).state++;
    await tester.pumpAndSettle();

    expect(
      container.read(codEligibilityProvider).eligibility.isLocked,
      isFalse,
    );
    expect(find.byKey(const Key('cod-advisory-notice')), findsNothing);
  });

  testWidgets('fits a small dark screen in Filipino', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    documents.set('rejected', cod: false);
    await container
        .read(appLanguageProvider.notifier)
        .setLanguage(AppLanguage.filipino);
    addTearDown(
      () => container
          .read(appLanguageProvider.notifier)
          .setLanguage(AppLanguage.english),
    );

    await open(tester, theme: ThemeData.dark());

    expect(find.text('Hindi na-approve ang iyong ID'), findsWidgets);
    expect(find.text('Mag-submit ulit'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
