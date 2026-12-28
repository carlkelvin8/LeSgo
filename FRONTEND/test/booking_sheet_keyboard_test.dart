import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/presentation/widgets/booking/common/order_design.dart';

/// Opening the keyboard shrinks the booking sheet. The field being typed in
/// must keep its focus, or the keyboard closes and the text is lost.
void main() {
  testWidgets('a focused field keeps its focus when the sheet shrinks', (
    tester,
  ) async {
    final text = TextEditingController();
    addTearDown(text.dispose);

    Widget sheet(double height) => MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.bottomCenter,
          child: SizedBox(
            height: height,
            child: OrderBookingSheet(
              title: 'Parcel route',
              handle: const SizedBox(height: 10),
              action: const Text('Book'),
              children: [
                const Text('Item details'),
                TextField(controller: text),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.pumpWidget(sheet(400));
    await tester.tap(find.byType(TextField));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);

    for (final height in [300.0, 230.0, 160.0]) {
      await tester.pumpWidget(sheet(height));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue, reason: 'at $height');
    }
    tester.testTextInput.enterText('QA documents');
    expect(text.text, 'QA documents');
  });
}
