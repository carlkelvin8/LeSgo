import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:lezgo_rider/presentation/widgets/register/merchant/info/merchant_location_pin_picker.dart';

void main() {
  testWidgets('pin map owns its gestures inside a scrolling form', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            children: [
              MerchantLocationPinPicker(
                latitude: 18.6075,
                longitude: 121.083,
                onLocationChanged: (_, _) {},
              ),
            ],
          ),
        ),
      ),
    );

    final map = tester.widget<GoogleMap>(find.byType(GoogleMap));
    final recognizers = map.gestureRecognizers.map((f) => f.type).toList();
    expect(
      recognizers,
      contains(OneSequenceGestureRecognizer),
      reason: 'without an eager recogniser the ListView steals pinch/pan and the map jumps',
    );
    expect(map.gestureRecognizers.single.constructor(), isA<EagerGestureRecognizer>());
  });

  testWidgets('pin map has zoom in and zoom out buttons', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MerchantLocationPinPicker(
            latitude: 18.6075,
            longitude: 121.083,
            onLocationChanged: (_, _) {},
          ),
        ),
      ),
    );

    expect(find.bySemanticsLabel('Zoom in'), findsOneWidget);
    expect(find.bySemanticsLabel('Zoom out'), findsOneWidget);
    // Tapping before the map is ready must not throw.
    await tester.tap(find.byIcon(Icons.add));
    await tester.tap(find.byIcon(Icons.remove));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  Future<GoogleMap> pumpPicker(
    WidgetTester tester, {
    double? lat,
    double? lng,
    LatLng? fallback,
    Future<LatLng?> Function()? lookup,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MerchantLocationPinPicker(
            latitude: lat,
            longitude: lng,
            fallbackCenter: fallback,
            locationLookup: lookup ?? () async => null,
            onLocationChanged: (_, _) {},
          ),
        ),
      ),
    );
    return tester.widget<GoogleMap>(find.byType(GoogleMap));
  }

  testWidgets('a saved pin opens the map on that pin, zoomed in', (tester) async {
    final map = await pumpPicker(tester, lat: 18.25, lng: 121.5);
    expect(map.initialCameraPosition.target, const LatLng(18.25, 121.5));
    expect(map.initialCameraPosition.zoom, MerchantLocationPinPicker.pinnedZoom);
    expect(map.markers.single.position, const LatLng(18.25, 121.5));
  });

  testWidgets('a new branch opens at the store, with no pin until the merchant places one', (tester) async {
    var lookedUp = false;
    final map = await pumpPicker(
      tester,
      fallback: const LatLng(18.6, 121.1),
      lookup: () async {
        lookedUp = true;
        return null;
      },
    );
    expect(map.initialCameraPosition.target, const LatLng(18.6, 121.1));
    expect(map.markers, isEmpty, reason: 'no fake pin in a place the merchant never chose');
    expect(lookedUp, isFalse, reason: 'the store location is better than the phone location');
  });

  testWidgets('with nothing known it starts in Cagayan, not Mindanao, and asks for nothing', (tester) async {
    final map = await pumpPicker(tester);
    expect(map.initialCameraPosition.target, MerchantLocationPinPicker.defaultCenter);
    expect(MerchantLocationPinPicker.defaultCenter.latitude, greaterThan(17));
  });

  testWidgets('shows a loading state until the map is ready', (tester) async {
    await pumpPicker(tester, lat: 18.25, lng: 121.5);
    // Platform map views never report ready in widget tests.
    expect(find.text('Loading map…'), findsOneWidget);
  });

  testWidgets('the loading spinner stops even if the map never reports ready', (tester) async {
    await pumpPicker(tester, lat: 18.25, lng: 121.5);
    // Forms around the picker use pumpAndSettle; an endless spinner hangs them.
    await tester.pumpAndSettle();
    expect(find.text('Loading map…'), findsNothing);
    expect(find.bySemanticsLabel('Zoom in'), findsOneWidget);
  });
}
