import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/utils/validators/register_validator.dart';
import 'package:lesgo/presentation/widgets/auth/register/birthday_field.dart';

void main() {
  testWidgets('picking a birthday clears its error', (tester) async {
    final form = GlobalKey<FormState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            key: form,
            child: BirthdayField(
              controller: TextEditingController(),
              validator: RegisterValidator.birthday,
            ),
          ),
        ),
      ),
    );
    form.currentState!.validate();
    await tester.pump();
    expect(find.text('Please select your birthday'), findsOneWidget);

    await tester.tap(find.byType(BirthdayField));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    expect(find.text('01/01/2000'), findsOneWidget);
    expect(find.text('Please select your birthday'), findsNothing);
  });
}
