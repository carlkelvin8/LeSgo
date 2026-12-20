import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lesgo/core/constants/api_constants.dart';
import 'package:lesgo/main.dart' as app;
import 'package:lesgo/presentation/screens/auth/login_screen.dart';
import 'package:lesgo/presentation/screens/main/home_screen.dart';

const _customerEmail = String.fromEnvironment(
  'LES_GO_TEST_CUSTOMER_EMAIL',
  defaultValue: 'customer@lesgo.test',
);
const _customerPassword = String.fromEnvironment(
  'LES_GO_TEST_CUSTOMER_PASSWORD',
  defaultValue: 'password',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('seeded customer can log in and reach Home', (tester) async {
    expect(
      ApiConstants.baseUrl.contains('127.0.0.1') ||
          ApiConstants.baseUrl.contains('localhost'),
      isTrue,
      reason: 'Run this test only against the isolated local API.',
    );

    await app.main();
    final loginScreen = find.byType(LoginScreen);
    for (var i = 0; i < 240 && loginScreen.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(loginScreen, findsOneWidget);

    final fields = find.descendant(
      of: find.byType(Form),
      matching: find.byType(TextFormField),
    );
    expect(fields, findsNWidgets(2));
    await tester.enterText(fields.at(0), _customerEmail);
    await tester.enterText(fields.at(1), _customerPassword);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    await tester.tap(find.text('Log In'));

    final home = find.byType(HomeScreen);
    for (var i = 0; i < 240 && home.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    expect(home, findsOneWidget);
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
