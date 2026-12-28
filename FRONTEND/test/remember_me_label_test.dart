import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/presentation/widgets/auth/login/remember_me_checkbox.dart';

void main() {
  testWidgets('tapping the words ticks the box', (tester) async {
    bool? ticked;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RememberMeCheckbox(
            value: false,
            onChanged: (value) => ticked = value,
          ),
        ),
      ),
    );

    await tester.tap(find.text('Remember for 30 days'));

    expect(ticked, isTrue);
  });
}
