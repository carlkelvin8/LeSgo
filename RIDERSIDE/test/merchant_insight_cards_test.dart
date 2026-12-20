import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_analytics_provider.dart';
import 'package:lezgo_rider/presentation/widgets/main/merchantside/analytics/merchant_popular_items_section.dart';
import 'package:lezgo_rider/presentation/widgets/main/merchantside/analytics/merchant_revenue_chart.dart';

const _days = ['Fri', 'Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu'];

MerchantAnalyticsSummary _summary({
  List<double>? revenue,
  List<MerchantTopItem>? top,
  int orders = 19,
}) {
  final r = revenue ?? [0, 440, 300, 980, 520, 0, 240];
  return MerchantAnalyticsSummary(
    totalOrders: orders,
    totalRevenue: r.fold(0.0, (a, b) => a + b),
    trend: [
      for (var i = 0; i < r.length; i++)
        MerchantTrendPoint(
          label: i < _days.length ? _days[i] : '',
          orderCount: r[i] > 0 ? 1 : 0,
          revenue: r[i],
        ),
    ],
    topItems:
        top ??
        const [
          MerchantTopItem(name: 'Spicy Chickenjoy', quantitySold: 12, revenue: 1440),
          MerchantTopItem(name: 'Burger Steak', quantitySold: 7, revenue: 630),
          MerchantTopItem(name: 'Peach Mango Pie', quantitySold: 4, revenue: 240),
        ],
  );
}

Future<void> _pump(
  WidgetTester tester,
  MerchantAnalyticsSummary s, {
  Size size = const Size(393, 852),
  double textScale = 1,
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        merchantAnalyticsSummaryProvider.overrideWithValue(AsyncData(s)),
      ],
      child: MaterialApp(
        theme: theme,
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
          child: const Scaffold(
            body: SingleChildScrollView(
              padding: EdgeInsets.all(16),
              child: Column(
                children: [
                  MerchantRevenueChart(),
                  SizedBox(height: 14),
                  MerchantPopularItemsSection(),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('revenue card shows total, average, peak and best day', (t) async {
    await _pump(t, _summary());
    expect(find.text('Revenue Trend'), findsOneWidget);
    expect(find.text('PHP 2,480.00'), findsOneWidget);
    expect(find.textContaining('avg ₱354.29/day'), findsOneWidget);
    expect(find.text('₱980'), findsOneWidget); // peak tooltip
    expect(find.text('Best day'), findsOneWidget);
    expect(find.text('Mon'), findsNWidgets(2)); // axis + best day
    expect(find.text('19'), findsOneWidget);
  });

  testWidgets('no sales: no tooltip and no average', (t) async {
    await _pump(t, _summary(revenue: [0, 0, 0, 0, 0, 0, 0], orders: 0));
    expect(find.textContaining('avg'), findsNothing);
    expect(find.textContaining('₱'), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('hourly labels that are empty fall back to peak sales', (t) async {
    await _pump(t, _summary(revenue: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 50]));
    expect(find.text('Peak sales'), findsOneWidget);
    expect(find.text('₱50'), findsWidgets);
  });

  testWidgets('top sellers list rank, units, revenue', (t) async {
    await _pump(t, _summary());
    expect(find.text('Top Sellers'), findsOneWidget);
    expect(find.text('Spicy Chickenjoy'), findsOneWidget);
    expect(find.text('12 sold'), findsOneWidget);
    expect(find.text('PHP 1,440.00'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
  });

  testWidgets('empty top items hides the card', (t) async {
    await _pump(t, _summary(top: const []));
    expect(find.text('Top Sellers'), findsNothing);
  });

  for (final dark in [false, true]) {
    for (final size in const [Size(320, 640), Size(360, 740), Size(393, 852)]) {
      for (final scale in const [1.0, 1.3]) {
        testWidgets('no overflow dark=$dark $size x$scale', (t) async {
          await _pump(
            t,
            _summary(
              top: const [
                MerchantTopItem(
                  name: 'A very long item name that must be cut with an ellipsis',
                  quantitySold: 1234,
                  revenue: 123456.78,
                ),
              ],
            ),
            size: size,
            textScale: scale,
            theme: dark ? ThemeData.dark() : ThemeData.light(),
          );
          expect(t.takeException(), isNull);
        });
      }
    }
  }
}
