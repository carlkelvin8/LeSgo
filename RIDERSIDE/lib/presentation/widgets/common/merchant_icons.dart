import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// One icon on a 24x24 grid: round-capped line work in [strokes], plus an
/// optional closed shape in [tint] that is filled softly when the icon is
/// drawn duotone (used for the active bottom-nav tab).
class MerchantIconData {
  final String name;
  final String strokes;
  final String tint;
  const MerchantIconData(this.name, this.strokes, {this.tint = ''});
}

/// The merchant app's icon set. Every icon shares the same 24px grid, 1.75
/// stroke, round caps and round joins so they carry the same visual weight.
abstract final class MerchantIcons {
  // ── Controls ───────────────────────────────────────────────────────────────
  static const search = MerchantIconData(
    'search',
    '<circle cx="11" cy="11" r="6.5"/><path d="M16 16l4.5 4.5"/>',
  );
  static const filter = MerchantIconData(
    'filter',
    '<path d="M4 7h8M18 7h2M4 17h2M12 17h8"/>'
        '<circle cx="15" cy="7" r="2.5"/><circle cx="9" cy="17" r="2.5"/>',
  );
  static const close = MerchantIconData('close', '<path d="M6.5 6.5l11 11M17.5 6.5l-11 11"/>');
  static const plus = MerchantIconData('plus', '<path d="M12 5v14M5 12h14"/>');
  static const minus = MerchantIconData('minus', '<path d="M5 12h14"/>');
  static const check = MerchantIconData('check', '<path d="M5 12.5l4.5 4.5L19 7.5"/>');

  // ── Item actions ───────────────────────────────────────────────────────────
  static const edit = MerchantIconData(
    'edit',
    '<path d="M15.5 4.5a2.1 2.1 0 0 1 3 3L8 18l-4.5 1L4.5 14.5z"/>'
        '<path d="M13.5 6.5l3 3"/>',
  );
  static const copy = MerchantIconData(
    'copy',
    '<rect x="9" y="9" width="11" height="11" rx="2.5"/>'
        '<path d="M5.5 15A1.5 1.5 0 0 1 4 13.5v-8A1.5 1.5 0 0 1 5.5 4h8A1.5 1.5 0 0 1 15 5.5"/>',
  );
  static const trash = MerchantIconData(
    'trash',
    '<path d="M4 7h16M10 11v5M14 11v5"/>'
        '<path d="M6 7l.9 11.2A2 2 0 0 0 8.9 20h6.2a2 2 0 0 0 2-1.8L18 7"/>'
        '<path d="M9 7V5a1.5 1.5 0 0 1 1.5-1.5h3A1.5 1.5 0 0 1 15 5v2"/>',
  );

  // ── Stock status ───────────────────────────────────────────────────────────
  static const grid = MerchantIconData(
    'grid',
    '<rect x="4" y="4" width="6.5" height="6.5" rx="1.8"/>'
        '<rect x="13.5" y="4" width="6.5" height="6.5" rx="1.8"/>'
        '<rect x="4" y="13.5" width="6.5" height="6.5" rx="1.8"/>'
        '<rect x="13.5" y="13.5" width="6.5" height="6.5" rx="1.8"/>',
  );
  static const inStock = MerchantIconData(
    'inStock',
    '<circle cx="12" cy="12" r="8.5"/><path d="M8.5 12.3l2.5 2.5 4.5-5"/>',
  );
  static const lowStock = MerchantIconData(
    'lowStock',
    '<path d="M12 4.5l8.5 15h-17z"/><path d="M12 10.5v3.5M12 17h.01"/>',
  );
  static const soldOut = MerchantIconData(
    'soldOut',
    '<circle cx="12" cy="12" r="8.5"/><path d="M6 6l12 12"/>',
  );

  // ── Categories ─────────────────────────────────────────────────────────────
  static const utensils = MerchantIconData(
    'utensils',
    '<path d="M6.5 3.5v5a2.5 2.5 0 0 0 5 0v-5M9 11v9.5"/>'
        '<path d="M17.5 20.5v-17c-2.3.7-3.5 3.3-3.5 6.2 0 1.9 1.4 3.3 3.5 3.3"/>',
  );
  static const drumstick = MerchantIconData(
    'drumstick',
    '<circle cx="14.5" cy="9.5" r="6"/><path d="M10.2 13.8L7.5 16.5"/>'
        '<circle cx="5.6" cy="16.6" r="1.5"/><circle cx="7.4" cy="18.4" r="1.5"/>',
  );
  static const burger = MerchantIconData(
    'burger',
    '<path d="M4 11a8 6 0 0 1 16 0z"/><path d="M3.5 14.5h17"/>'
        '<path d="M5 17.5h14v1a2.5 2.5 0 0 1-2.5 2.5h-9A2.5 2.5 0 0 1 5 18.5z"/>',
  );
  static const cup = MerchantIconData(
    'cup',
    '<path d="M6.5 8h11l-1.2 11a2 2 0 0 1-2 1.8h-5.6a2 2 0 0 1-2-1.8z"/>'
        '<path d="M5.5 8h13M12 8V3.5l3-1"/>',
  );
  static const dessert = MerchantIconData(
    'dessert',
    '<path d="M7 11a5 5 0 0 1 10 0z"/><path d="M8 11l4 9.5 4-9.5"/>',
  );
  static const bowl = MerchantIconData(
    'bowl',
    '<path d="M4 11h16a8 8 0 0 1-16 0z"/><path d="M9 21h6M9 3.5v2.5M12 3.5v2.5M15 3.5v2.5"/>',
  );

  // ── Bottom navigation (active tab fills the tint shape) ────────────────────
  static const orders = MerchantIconData(
    'orders',
    '<path d="M6 3.5h12v17l-3-2-3 2-3-2-3 2z"/><path d="M9.5 8.5h5M9.5 12h5"/>',
    tint: '<path d="M6 3.5h12v17l-3-2-3 2-3-2-3 2z"/>',
  );
  static const book = MerchantIconData(
    'book',
    '<rect x="4" y="5" width="16" height="15" rx="3"/><path d="M4 10h16M8.5 3v4M15.5 3v4"/>',
    tint: '<rect x="4" y="5" width="16" height="15" rx="3"/>',
  );
  static const wallet = MerchantIconData(
    'wallet',
    '<rect x="3" y="7" width="18" height="13" rx="3"/>'
        '<path d="M16 7V5.8A1.8 1.8 0 0 0 14.2 4H6a3 3 0 0 0-3 3"/>'
        '<circle cx="16.5" cy="13.5" r=".9"/>',
    tint: '<rect x="3" y="7" width="18" height="13" rx="3"/>',
  );
  static const user = MerchantIconData(
    'user',
    '<circle cx="12" cy="8" r="4"/><path d="M4.5 20.5a7.5 7.5 0 0 1 15 0"/>',
    tint: '<circle cx="12" cy="8" r="4"/>',
  );


  // ── Profile and settings ───────────────────────────────────────────────────
  static const store = MerchantIconData(
    'store',
    '<path d="M3.5 9.5L5 4.5h14l1.5 5v1a2.5 2.5 0 0 1-5 0 2.5 2.5 0 0 1-5 0 2.5 2.5 0 0 1-5 0z"/>'
        '<path d="M5 13v7h14v-7M10 20v-4h4v4"/>',
  );
  static const clock = MerchantIconData(
    'clock',
    '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  );
  static const phone = MerchantIconData(
    'phone',
    '<path d="M6.5 3.5h3l1.5 4-2 1.3a10 10 0 0 0 5.2 5.2l1.3-2 4 1.5v3a2 2 0 0 1-2 2A15.5 15.5 0 0 1 4.5 5.5a2 2 0 0 1 2-2z"/>',
  );
  static const mail = MerchantIconData(
    'mail',
    '<rect x="3.5" y="5.5" width="17" height="13" rx="3"/><path d="M4.5 8.5l7.5 5 7.5-5"/>',
  );
  static const bag = MerchantIconData(
    'bag',
    '<path d="M5.5 8h13l-1 11.5a1.5 1.5 0 0 1-1.5 1.4H8a1.5 1.5 0 0 1-1.5-1.4z"/>'
        '<path d="M9 8V7a3 3 0 0 1 6 0v1"/>',
  );
  static const coins = MerchantIconData(
    'coins',
    '<ellipse cx="12" cy="6" rx="7" ry="3"/>'
        '<path d="M5 6v6c0 1.7 3.1 3 7 3s7-1.3 7-3V6M5 12v6c0 1.7 3.1 3 7 3s7-1.3 7-3v-6"/>',
  );
  static const xCircle = MerchantIconData(
    'xCircle',
    '<circle cx="12" cy="12" r="8.5"/><path d="M9 9l6 6M15 9l-6 6"/>',
  );
  static const barChart = MerchantIconData(
    'barChart',
    '<path d="M5.5 20v-7M12 20V5M18.5 20v-10"/>',
  );
  static const flame = MerchantIconData(
    'flame',
    '<path d="M12 3c.6 3.2 4.5 5.1 4.5 9.4A4.5 4.5 0 0 1 12 17a4.5 4.5 0 0 1-4.5-4.6c0-1.7.8-2.9 1.8-3.9.2 1.3.9 2 1.7 2.3C11 8.3 11.2 5.5 12 3z"/><path d="M10 20.5h4"/>',
  );
  static const star = MerchantIconData(
    'star',
    '<path d="M12 3.8l2.5 5.2 5.7.8-4.1 4 1 5.7-5.1-2.7-5.1 2.7 1-5.7-4.1-4 5.7-.8z"/>',
  );
  static const moon = MerchantIconData(
    'moon',
    '<path d="M20 14.5A8 8 0 1 1 9.5 4a6.5 6.5 0 0 0 10.5 10.5z"/>',
  );
  static const globe = MerchantIconData(
    'globe',
    '<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17"/>'
        '<path d="M12 3.5c2.5 2.3 3.8 5.2 3.8 8.5s-1.3 6.2-3.8 8.5c-2.5-2.3-3.8-5.2-3.8-8.5S9.5 5.8 12 3.5z"/>',
  );
  static const headset = MerchantIconData(
    'headset',
    '<path d="M4.5 14v-2a7.5 7.5 0 0 1 15 0v2"/>'
        '<path d="M4.5 13.5h3v5H6A1.5 1.5 0 0 1 4.5 17zM19.5 13.5h-3v5H18a1.5 1.5 0 0 0 1.5-1.5z"/>'
        '<path d="M18.5 18.5c0 1.5-2 2.5-5 2.5"/>',
  );
  static const shield = MerchantIconData(
    'shield',
    '<path d="M12 3.5l7 2.5v5.5c0 4.3-2.8 7.6-7 9-4.2-1.4-7-4.7-7-9V6z"/>'
        '<path d="M9 12l2.2 2.2L15.2 10"/>',
  );
  static const bell = MerchantIconData(
    'bell',
    '<path d="M6 16.5V11a6 6 0 0 1 12 0v5.5l1.5 2h-15z"/><path d="M10 20.5a2.2 2.2 0 0 0 4 0"/>',
  );
  static const mapPin = MerchantIconData(
    'mapPin',
    '<path d="M12 21s-6.5-5.7-6.5-11a6.5 6.5 0 0 1 13 0c0 5.3-6.5 11-6.5 11z"/><circle cx="12" cy="10" r="2.4"/>',
  );
  static const users = MerchantIconData(
    'users',
    '<circle cx="9" cy="8.5" r="3.2"/><path d="M3.5 19.5a5.5 5.5 0 0 1 11 0"/>'
        '<circle cx="17" cy="9.5" r="2.5"/><path d="M16.5 14.3a5 5 0 0 1 4.5 5"/>',
  );
  static const printer = MerchantIconData(
    'printer',
    '<path d="M7 9V4h10v5"/><rect x="4" y="9" width="16" height="8" rx="2.5"/><path d="M7 14h10v6H7z"/>',
  );
  static const helpCircle = MerchantIconData(
    'helpCircle',
    '<circle cx="12" cy="12" r="8.5"/>'
        '<path d="M9.7 9.6a2.4 2.4 0 1 1 3.4 2.2c-.7.4-1.1.9-1.1 1.7M12 16.8h.01"/>',
  );
  static const gift = MerchantIconData(
    'gift',
    '<rect x="4" y="9" width="16" height="4" rx="1.5"/><path d="M5.5 13v7h13v-7M12 9v11"/>'
        '<path d="M12 9c-1-3-4.5-3.5-4.5-1.3S10 9 12 9zM12 9c1-3 4.5-3.5 4.5-1.3S14 9 12 9z"/>',
  );
  static const chevronRight = MerchantIconData('chevronRight', '<path d="M9.5 6l6 6-6 6"/>');
  static const chevronsUpDown = MerchantIconData(
    'chevronsUpDown',
    '<path d="M8 9.5l4-4 4 4M8 14.5l4 4 4-4"/>',
  );
  static const logout = MerchantIconData(
    'logout',
    '<path d="M10 4H7a2.5 2.5 0 0 0-2.5 2.5v11A2.5 2.5 0 0 0 7 20h3"/><path d="M15 8l4 4-4 4M19 12H9.5"/>',
  );

  static const all = [
    search, filter, close, plus, minus, check, edit, copy, trash, grid, //
    inStock, lowStock, soldOut, utensils, drumstick, burger, cup, dessert,
    bowl, orders, book, wallet, user, //
    store, clock, phone, mail, bag, coins, xCircle, barChart, flame, star, moon,
    globe, headset, shield, bell, mapPin, users, printer, helpCircle, gift,
    chevronRight, chevronsUpDown, logout,
  ];

  /// Picks the category icon from its name; unknown names get [utensils].
  static MerchantIconData forCategory(String name) {
    final n = name.toLowerCase();
    bool has(List<String> words) => words.any(n.contains);
    if (has(['chicken', 'fried', 'wings', 'drumstick'])) return drumstick;
    if (has(['burger', 'sandwich', 'sub '])) return burger;
    if (has([
      'drink', 'beverage', 'coffee', 'tea', 'juice', 'soda', 'shake', 'float',
    ])) {
      return cup;
    }
    if (has([
      'dessert', 'sweet', 'cake', 'pie', 'ice cream', 'sundae', 'pastry',
    ])) {
      return dessert;
    }
    if (has([
      'spaghetti', 'pasta', 'noodle', 'palabok', 'soup', 'meal', 'rice', 'bowl',
    ])) {
      return bowl;
    }
    return utensils;
  }
}

String _hex(Color c) =>
    '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

final Map<String, String> _svgCache = {};

/// Builds the SVG for [icon]. Exposed so tests can check the markup.
String merchantIconSvg(
  MerchantIconData icon,
  Color color, {
  bool duotone = false,
  double strokeWidth = 1.75,
}) {
  final key = '${icon.name}|${color.toARGB32()}|$duotone|$strokeWidth';
  return _svgCache.putIfAbsent(key, () {
    final hex = _hex(color);
    final tint = duotone && icon.tint.isNotEmpty
        ? '<g fill="$hex" fill-opacity="0.18" stroke="none">${icon.tint}</g>'
        : '';
    return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none">'
        '$tint<g stroke="$hex" stroke-width="$strokeWidth" '
        'stroke-linecap="round" stroke-linejoin="round" fill="none">'
        '${icon.strokes}</g></svg>';
  });
}

/// Draws a [MerchantIconData] at [size] in [color] (default: ambient icon
/// colour). Decorative by default; pass [semanticLabel] when it stands alone.
class MerchantIcon extends StatelessWidget {
  final MerchantIconData icon;
  final double size;
  final Color? color;
  final bool duotone;
  final double strokeWidth;
  final String? semanticLabel;

  const MerchantIcon(
    this.icon, {
    super.key,
    this.size = 20,
    this.color,
    this.duotone = false,
    this.strokeWidth = 1.75,
    this.semanticLabel,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? IconTheme.of(context).color ?? const Color(0xFF302B36);
    return SvgPicture.string(
      merchantIconSvg(icon, c, duotone: duotone, strokeWidth: strokeWidth),
      width: size,
      height: size,
      semanticsLabel: semanticLabel,
      excludeFromSemantics: semanticLabel == null,
    );
  }
}
