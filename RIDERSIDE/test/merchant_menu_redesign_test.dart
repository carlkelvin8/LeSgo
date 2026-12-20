import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/data/data_source/dto/merchant/menu_item_dto.dart';
import 'package:lezgo_rider/data/data_source/merchant_remote_datasource.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_inventory_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_menu_provider.dart';
import 'package:lezgo_rider/presentation/screens/main/merchantside/views/merchant_menu_view.dart';
import 'package:lezgo_rider/presentation/widgets/common/merchant_icons.dart';

MenuItemDto _item(
  int id,
  String name, {
  int categoryId = 7,
  int? stock,
  bool available = true,
  String? description,
}) => MenuItemDto.fromJson({
  'id': id,
  'partner_id': 5,
  'menu_category_id': categoryId,
  'name': name,
  'description': description,
  'price': 100 + id,
  'is_available': available,
  if (stock != null)
    'options': {
      '_inventory': {
        'stock': stock,
        'track_stock': true,
        'auto_hide_when_empty': true,
      },
    },
});

// 1 plentiful, 1 low, 1 sold out, 1 untracked, 1 hidden-untracked.
List<MenuItemDto> _items() => [
  _item(1, 'Spicy Chickenjoy', stock: 20),
  _item(2, 'Burger Steak', stock: 3, description: 'with mushroom gravy'),
  _item(3, 'Peach Mango Pie', stock: 0, available: false),
  _item(4, 'Iced Tea'),
  _item(5, 'Retired Special', available: false),
];

MenuResponse _menu(List<MenuItemDto> items) => MenuResponse(
  categories: [
    MenuCategoryDto(
      id: 7,
      partnerId: 5,
      name: 'Chickenjoy',
      iconEmoji: '🍗',
      availableItems: items,
    ),
  ],
);

Future<void> _pump(
  WidgetTester tester, {
  List<MenuItemDto>? items,
  Size size = const Size(393, 852),
  bool canEdit = true,
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final data = items ?? _items();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        merchantMenuProvider.overrideWith((ref) async => _menu(data)),
        merchantMenuItemsProvider.overrideWith((ref) async => data),
        canEditMerchantMenuProvider.overrideWith((ref) => canEdit),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: const Scaffold(body: MerchantMenuView()),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
}

Finder _icon(MerchantIconData icon) => find.byWidgetPredicate(
  (w) => w is MerchantIcon && w.icon == icon,
);

void main() {
  group('inventory counts and search helpers', () {
    test('counts follow the same rules as the list filter', () {
      final items = _items();
      final counts = countMenuItemsByInventory(items);

      for (final f in MerchantInventoryFilter.values) {
        expect(
          counts[f],
          filterMenuItemsByInventory(items, f).length,
          reason: '$f',
        );
      }
      expect(counts[MerchantInventoryFilter.all], 5);
      expect(counts[MerchantInventoryFilter.lowStock], 1); // only the one with 3 left
      expect(counts[MerchantInventoryFilter.soldOut], 2);
    });

    test('search matches name or description, case-insensitively', () {
      final items = _items();
      expect(searchMenuItems(items, 'chicken').map((e) => e.id), [1]);
      expect(searchMenuItems(items, 'MUSHROOM').map((e) => e.id), [2]);
      expect(searchMenuItems(items, '  iced ').map((e) => e.id), [4]);
      expect(searchMenuItems(items, 'zzz'), isEmpty);
      expect(searchMenuItems(items, ''), items);
    });
  });

  group('MerchantMenuView', () {
    testWidgets('shows filter chips with live counts', (tester) async {
      await _pump(tester);

      expect(find.text('All (5)'), findsOneWidget);
      expect(find.text('In Stock (3)'), findsOneWidget);
      expect(find.text('Low Stock (1)'), findsOneWidget);
      expect(find.text('Sold Out (2)'), findsOneWidget);
    });

    testWidgets('inventory filter narrows the grid', (tester) async {
      await _pump(tester);
      await tester.ensureVisible(find.text('Sold Out (2)'));
      await tester.tap(find.text('Sold Out (2)'));
      await tester.pump();

      expect(find.text('Peach Mango Pie'), findsOneWidget);
      expect(find.text('Retired Special'), findsOneWidget);
      expect(find.text('Spicy Chickenjoy'), findsNothing);
    });

    testWidgets('search narrows the grid and can be cleared', (tester) async {
      await _pump(tester);
      await tester.enterText(find.byType(TextField), 'gravy');
      await tester.pump();

      expect(find.text('Burger Steak'), findsOneWidget);
      expect(find.text('Spicy Chickenjoy'), findsNothing);

      await tester.tap(find.byTooltip('Clear search'));
      await tester.pump();
      expect(find.text('Spicy Chickenjoy'), findsOneWidget);
    });

    testWidgets('card has merchant actions and no customer actions', (
      tester,
    ) async {
      await _pump(tester);

      expect(find.byTooltip('Edit'), findsWidgets);
      expect(find.byTooltip('Copy'), findsWidgets);
      expect(find.byTooltip('Delete'), findsWidgets);
      expect(find.textContaining('Add to cart', findRichText: true), findsNothing);
      expect(find.byIcon(Icons.favorite_border), findsNothing);
      expect(find.byIcon(Icons.shopping_cart_outlined), findsNothing);
    });

    testWidgets('uses the premium line icons across the screen', (tester) async {
      await _pump(tester);

      expect(_icon(MerchantIcons.search), findsOneWidget);
      expect(_icon(MerchantIcons.filter), findsOneWidget);
      expect(_icon(MerchantIcons.edit), findsWidgets);
      expect(_icon(MerchantIcons.copy), findsWidgets);
      expect(_icon(MerchantIcons.trash), findsWidgets);
      // The category icon comes from its name ("Chickenjoy").
      expect(_icon(MerchantIcons.drumstick), findsOneWidget);
      // A tracked item shows its stock controls.
      expect(_icon(MerchantIcons.minus), findsWidgets);
      // Stock filters carry their status icons.
      expect(_icon(MerchantIcons.inStock), findsWidgets);
      expect(_icon(MerchantIcons.lowStock), findsWidgets);
      expect(_icon(MerchantIcons.soldOut), findsWidgets);
    });

    testWidgets('status pills show on the cards', (tester) async {
      await _pump(tester);

      expect(find.text('In Stock'), findsWidgets);
      expect(find.text('Low Stock'), findsWidgets);
      expect(find.text('Sold Out'), findsWidgets);
    });

    testWidgets('view-only staff see no edit actions', (tester) async {
      await _pump(tester, canEdit: false);

      expect(find.text('Spicy Chickenjoy'), findsOneWidget);
      expect(find.byTooltip('Edit'), findsNothing);
      expect(find.byTooltip('Delete'), findsNothing);
    });

    testWidgets('delete asks for confirmation before deleting', (tester) async {
      await _pump(tester);
      await tester.tap(find.byTooltip('Delete').first);
      await tester.pumpAndSettle();

      expect(find.textContaining('This cannot be undone'), findsOneWidget);
    });

    testWidgets('empty filter result shows an empty state', (tester) async {
      await _pump(tester, items: [_item(1, 'Only Item', stock: 20)]);
      await tester.ensureVisible(find.text('Sold Out (0)'));
      await tester.tap(find.text('Sold Out (0)'));
      await tester.pump();

      expect(find.text('Nothing found'), findsOneWidget);
    });

    testWidgets('untracked-only menu has no overflow and no stock row', (
      tester,
    ) async {
      await _pump(
        tester,
        size: const Size(320, 640),
        textScale: 1.3,
        items: [_item(1, 'Iced Tea'), _item(2, 'Plain Rice')],
      );
      expect(tester.takeException(), isNull);
      expect(_icon(MerchantIcons.minus), findsNothing);
    });

    for (final size in const [Size(320, 640), Size(360, 740), Size(393, 852)]) {
      for (final scale in const [1.0, 1.3]) {
        testWidgets('no overflow at $size, text x$scale', (tester) async {
          await _pump(tester, size: size, textScale: scale);
          expect(tester.takeException(), isNull);
        });
      }
    }
  });
}
