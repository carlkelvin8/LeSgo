import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/presentation/widgets/common/merchant_icons.dart';

void main() {
  test('icon names are unique', () {
    final names = MerchantIcons.all.map((i) => i.name).toList();
    expect(names.toSet().length, names.length);
  });

  test('svg uses the colour, round caps and the shared stroke weight', () {
    final svg = merchantIconSvg(MerchantIcons.edit, const Color(0xFF5F2D82));
    expect(svg, contains('#5f2d82'));
    expect(svg, contains('stroke-linecap="round"'));
    expect(svg, contains('stroke-linejoin="round"'));
    expect(svg, contains('stroke-width="1.75"'));
    expect(svg, isNot(contains('fill-opacity')));
  });

  test('duotone only tints icons that define a tint shape', () {
    const c = Color(0xFF5F2D82);
    expect(
      merchantIconSvg(MerchantIcons.orders, c, duotone: true),
      contains('fill-opacity'),
    );
    expect(
      merchantIconSvg(MerchantIcons.orders, c),
      isNot(contains('fill-opacity')),
    );
    expect(
      merchantIconSvg(MerchantIcons.search, c, duotone: true),
      isNot(contains('fill-opacity')),
    );
  });

  test('categories map to an icon by name, with a generic fallback', () {
    expect(MerchantIcons.forCategory('CHICKENJOY'), MerchantIcons.drumstick);
    expect(MerchantIcons.forCategory('Burgers'), MerchantIcons.burger);
    expect(MerchantIcons.forCategory('Drinks'), MerchantIcons.cup);
    expect(MerchantIcons.forCategory('DESSERTS AND SWEETS'), MerchantIcons.dessert);
    expect(MerchantIcons.forCategory('SUPERMEALS'), MerchantIcons.bowl);
    expect(MerchantIcons.forCategory('SPAGHETTI, PALABOK'), MerchantIcons.bowl);
    expect(MerchantIcons.forCategory('Sides'), MerchantIcons.utensils);
    expect(MerchantIcons.forCategory(''), MerchantIcons.utensils);
  });

  testWidgets('every icon renders, plain and duotone, without errors', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Wrap(
          children: [
            for (final icon in MerchantIcons.all) ...[
              MerchantIcon(icon, size: 24, color: Colors.purple),
              MerchantIcon(icon, size: 24, color: Colors.purple, duotone: true),
            ],
          ],
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.byType(SvgPicture), findsNWidgets(MerchantIcons.all.length * 2));
  });
}
