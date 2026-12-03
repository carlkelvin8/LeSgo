import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:lesgo/main.dart' as app;
import 'package:lesgo/presentation/screens/auth/login_screen.dart';
import 'package:lesgo/presentation/screens/main/home_screen.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('customer app reaches a launch destination on Android', (
    tester,
  ) async {
    await app.main();

    bool reachedDestination() =>
        find.byType(LoginScreen).evaluate().isNotEmpty ||
        find.byType(HomeScreen).evaluate().isNotEmpty;

    for (var i = 0; i < 240 && !reachedDestination(); i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }

    expect(reachedDestination(), isTrue);
    expect(tester.takeException(), isNull);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
