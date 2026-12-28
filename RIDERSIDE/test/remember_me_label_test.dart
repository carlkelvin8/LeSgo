import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/services/remember_me_service.dart';
import 'package:lezgo_rider/presentation/widgets/auth/merchant_login_content.dart';
import 'package:lezgo_rider/presentation/widgets/auth/rider_login_content.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Without the tick a restart signs the rider out, even in the middle of a trip.
void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    RememberMeService.resetForTests();
    await RememberMeService.init();
  });

  for (final (name, form) in [
    ('rider', const RiderLoginContent()),
    ('merchant', const MerchantLoginContent()),
  ]) {
    testWidgets('$name login: tapping the words ticks the box', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: form)),
          ),
        ),
      );
      await tester.pump();

      await tester.ensureVisible(find.text('Remember for 30 days'));
      await tester.tap(find.text('Remember for 30 days'));
      await tester.pump();

      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    });
  }
}
