import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/data/data_source/dto/merchant/menu_item_dto.dart';
import 'package:lezgo_rider/data/data_source/merchant_remote_datasource.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_menu_provider.dart';
import 'package:lezgo_rider/presentation/screens/main/merchantside/views/merchant_book_view.dart';

MenuItemDto _item(
  int id,
  String name, {
  int categoryId = 7,
  int? stock,
  bool available = true,
}) => MenuItemDto.fromJson({
  'id': id,
  'partner_id': 5,
  'menu_category_id': categoryId,
  'name': name,
  'price': 100 + id,
  'is_available': available,
  if (stock != null)
    'options': {
      '_inventory': {'stock': stock, 'track_stock': true, 'auto_hide_when_empty': true},
    },
});

final _items = [
  _item(1, 'Chickenjoy Combo', stock: 20),
  _item(2, 'Burger Steak', categoryId: 8, stock: 3),
  _item(3, 'Peach Mango Pie', categoryId: 8, stock: 0, available: false),
  _item(4, 'Iced Tea', categoryId: 8),
];

MenuResponse _menu() => MenuResponse(
  categories: [
    MenuCategoryDto(id: 7, partnerId: 5, name: 'Chickenjoy', availableItems: [_items[0]]),
    MenuCategoryDto(id: 8, partnerId: 5, name: 'Desserts', availableItems: _items.sublist(1)),
  ],
);

Future<void> _pump(
  WidgetTester tester, {
  Size size = const Size(393, 852),
  double textScale = 1,
  ThemeData? theme,
  List<MenuItemDto>? items,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final data = items ?? _items;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        merchantMenuProvider.overrideWith((ref) async => _menu()),
        merchantMenuItemsProvider.overrideWith((ref) async => data),
        canEditMerchantMenuProvider.overrideWith((ref) => true),
      ],
      child: MaterialApp(
        theme: theme,
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(textScale)),
          child: const Scaffold(body: MerchantBookView()),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  test('status follows the Menu tab stock rules', () {
    expect(bookItemStatus(_items[0]), BookItemStatus.inStock);
    expect(bookItemStatus(_items[1]), BookItemStatus.lowStock);
    expect(bookItemStatus(_items[2]), BookItemStatus.soldOut);
    expect(bookItemStatus(_items[3]), isNull); // untracked and available
    expect(bookItemStatus(_item(5, 'Hidden', available: false)), BookItemStatus.soldOut);
  });

  testWidgets('shows count, search, category chips and each name once', (t) async {
    await _pump(t);
    expect(find.text('4 items'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('All'), findsOneWidget);
    expect(find.text('Chickenjoy'), findsWidgets); // chip + card category
    expect(find.text('Chickenjoy Combo'), findsOneWidget);
    expect(find.text('In Stock'), findsOneWidget);
    expect(find.text('Low Stock'), findsOneWidget);
    expect(find.text('Sold Out'), findsOneWidget);
  });

  testWidgets('cards are filled white so the shadow does not tint them', (t) async {
    await _pump(t);
    final card = t
        .widgetList<DecoratedBox>(
          find.ancestor(of: find.text('Iced Tea'), matching: find.byType(DecoratedBox)),
        )
        .map((b) => b.decoration)
        .whereType<BoxDecoration>()
        .firstWhere((d) => d.boxShadow != null);
    expect(card.color, Colors.white);
  });

  testWidgets('category chip filters and All resets', (t) async {
    await _pump(t);
    await t.tap(find.text('Desserts').first);
    await t.pump();
    expect(find.text('Chickenjoy Combo'), findsNothing);
    expect(find.text('Burger Steak'), findsOneWidget);
    await t.tap(find.text('All').first);
    await t.pump();
    expect(find.text('Chickenjoy Combo'), findsOneWidget);
  });

  testWidgets('search narrows the grid and clears', (t) async {
    await _pump(t);
    await t.enterText(find.byType(TextField), 'iced');
    await t.pump();
    expect(find.text('Iced Tea'), findsOneWidget);
    expect(find.text('Burger Steak'), findsNothing);
    await t.tap(find.byTooltip('Clear search'));
    await t.pump();
    expect(find.text('Burger Steak'), findsOneWidget);
  });

  testWidgets('no match shows the empty state', (t) async {
    await _pump(t);
    await t.enterText(find.byType(TextField), 'zzzz');
    await t.pump();
    expect(find.text('Nothing found'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    for (final size in const [Size(320, 640), Size(360, 740), Size(393, 852), Size(800, 1000)]) {
      for (final scale in const [1.0, 1.3, 1.6]) {
        testWidgets('no overflow dark=$dark $size x$scale', (t) async {
          await _pump(
            t,
            size: size,
            textScale: scale,
            theme: dark ? ThemeData.dark() : ThemeData.light(),
            items: [
              _item(1, 'A very long dish name that needs two lines and more', stock: 3),
              _item(2, 'Burger Steak', categoryId: 8, stock: 20),
            ],
          );
          expect(t.takeException(), isNull);
        });
      }
    }
  }
}
