import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/presentation/provider/main/booking/driver_finding_provider.dart';
import 'package:lesgo/presentation/screens/main/booking/driver_finding_screen.dart';
import 'package:lesgo/data/data_source/order_remote_datasource.dart';

class _NoOrders implements OrderRemoteDataSource {
  @override
  dynamic noSuchMethod(Invocation i) => Completer<Never>().future;
}

class _Finding extends DriverFindingNotifier {
  _Finding() : super(orderDataSource: _NoOrders());
  @override
  Future<void> startFindingDriver(String orderId, String orderType) async {
    state = DriverFindingState(isSearching: true, orderId: orderId);
  }

  void show(DriverFindingState next) => state = next;
}

/// The order stays open and paid while the search runs, so no way out of this
/// screen may lead back to the Book button.
void main() {
  late _Finding finding;

  Future<void> open(WidgetTester tester) async {
    finding = _Finding();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [driverFindingProvider.overrideWith((ref) => finding)],
        child: MaterialApp(
          home: Builder(
            builder: (home) => TextButton(
              onPressed: () => Navigator.push(
                home,
                MaterialPageRoute<void>(
                  builder: (_) => Builder(
                    builder: (form) => TextButton(
                      onPressed: () => Navigator.push(
                        form,
                        MaterialPageRoute<void>(
                          builder: (_) => const DriverFindingScreen(
                            orderId: '34',
                            orderType: 'LesGo',
                          ),
                        ),
                      ),
                      child: const Text('Book'),
                    ),
                  ),
                ),
              ),
              child: const Text('Home'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Home'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Book'));
    await tester.pumpAndSettle();
    expect(find.text('Finding your driver...'), findsOneWidget);
  }

  testWidgets('a long search says the order is open and leads home', (
    tester,
  ) async {
    await open(tester);
    finding.show(
      DriverFindingState(isSearching: true, orderId: '34', takingLong: true),
    );
    await tester.pump();
    expect(find.textContaining("don't book again"), findsOneWidget);

    await tester.tap(find.text('Follow it from Home'));
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Book'), findsNothing);
  });

  testWidgets('the system back button leads home too', (tester) async {
    await open(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Book'), findsNothing);
  });

  testWidgets('a cancelled order can be booked again', (tester) async {
    await open(tester);
    finding.show(
      DriverFindingState(
        orderId: '34',
        error: 'Order was cancelled.',
        closed: true,
      ),
    );
    await tester.pump();
    expect(find.text('Try Again'), findsNothing);
    await tester.tap(find.text('Go Back'));
    await tester.pumpAndSettle();
    expect(find.text('Book'), findsOneWidget);
  });
}
