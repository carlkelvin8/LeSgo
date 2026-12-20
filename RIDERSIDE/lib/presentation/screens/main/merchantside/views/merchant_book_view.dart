import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/menu_item_options.dart';
import '../../../../../core/utils/merchant_item_inventory_utils.dart';
import '../../../../../data/data_source/dto/merchant/menu_item_dto.dart';
import '../../../../../data/data_source/merchant_remote_datasource.dart' show MenuResponse;
import '../../../../provider/main/merchantside/merchant_food_detail_provider.dart';
import '../../../../provider/main/merchantside/merchant_menu_provider.dart';
import '../../../../provider/main/merchantside/merchant_nav_provider.dart';
import '../../../../widgets/common/menu_image_widget.dart';
import '../../../../widgets/common/merchant_icons.dart';
import '../../../../widgets/main/merchantside/menu/merchant_menu_grid_card.dart'
    show kMerchantInStock, kMerchantLowStock, kMerchantPurple, kMerchantSoldOut;
import '../../../../widgets/main/merchantside/menu/merchant_menu_setup_card.dart';
import '../../food_detail_screen.dart';

/// Choices are stored as `{label, price}`; empty means the item has none.
List<MerchantFoodSizeOption> _bookChoices(List<MenuOptionChoice> choices) =>
    choices
        .where((choice) => choice.label.isNotEmpty)
        .map(
          (choice) =>
              MerchantFoodSizeOption(label: choice.label, price: choice.price),
        )
        .toList();

List<MerchantFoodSizeOption> bookItemSizes(Map<String, dynamic>? options) =>
    _bookChoices(MenuItemOptionGroups.fromApiMap(options).sizes);

List<MerchantFoodSizeOption> bookItemFlavors(Map<String, dynamic>? options) =>
    _bookChoices(MenuItemOptionGroups.fromApiMap(options).flavors);

List<MerchantFoodSizeOption> bookItemAddons(Map<String, dynamic>? options) =>
    _bookChoices(MenuItemOptionGroups.fromApiMap(options).addons);


/// Stock badge for a card, using the same rules as the Menu tab. Items that
/// don't track stock show a badge only when they are unavailable.
enum BookItemStatus { inStock, lowStock, soldOut }

BookItemStatus? bookItemStatus(MenuItemDto item) {
  final inv = MenuItemInventory.fromMenuItem(item);
  if (inv.isSoldOut || !item.isAvailable) return BookItemStatus.soldOut;
  if (!inv.trackStock) return null;
  return inv.isLowStock ? BookItemStatus.lowStock : BookItemStatus.inStock;
}

/// Card height for the Book grid: image plus name (2 lines), category and the
/// price row, all scaled with the user's text size.
double bookCardHeight({required double cardWidth, required TextScaler scaler}) {
  final image = cardWidth * 0.72;
  final name = scaler.scale(12.5) * 1.25 * 2;
  final cat = scaler.scale(10.5) * 1.25;
  final row = scaler.scale(14) * 1.3 > 26 ? scaler.scale(14) * 1.3 : 26.0;
  return 8 + image + 8 + name + 2 + cat + 6 + row + 8;
}

class MerchantBookView extends ConsumerStatefulWidget {
  const MerchantBookView({super.key});

  @override
  ConsumerState<MerchantBookView> createState() => _MerchantBookViewState();
}

class _MerchantBookViewState extends ConsumerState<MerchantBookView> {
  late final TextEditingController _search = TextEditingController(
    text: ref.read(merchantMenuSearchQueryProvider),
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setSearch(String q) =>
      ref.read(merchantMenuSearchQueryProvider.notifier).state = q;

  void _selectCategory(int? id) {
    HapticFeedback.selectionClick();
    ref.read(selectedCategoryProvider.notifier).state = id;
    _search.clear();
    _setSearch('');
  }

  void _openItem(MenuItemDto item) {
    Navigator.push(
      context,
      PageRouteBuilder(
        pageBuilder: (_, anim, _) => FadeTransition(
          opacity: anim,
          child: FoodDetailScreen(
            menuItemId: item.id,
            foodName: item.name,
            foodImage: item.imageUrl,
            price: 'PHP ${item.price.toStringAsFixed(2)}',
            description: item.description ?? '',
            sizes: bookItemSizes(item.options),
            flavors: bookItemFlavors(item.options),
            addons: bookItemAddons(item.options),
          ),
        ),
        transitionDuration: const Duration(milliseconds: 300),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final menuAsync = ref.watch(merchantMenuProvider);
    final selectedCategory = ref.watch(selectedCategoryProvider);
    final query = ref.watch(merchantMenuSearchQueryProvider);
    final items = ref.watch(filteredMenuItemsProvider);
    final searching = query.trim().isNotEmpty;
    final noCategories =
        menuAsync.hasValue &&
        !menuAsync.isLoading &&
        !menuAsync.hasError &&
        (menuAsync.value?.categories.isEmpty ?? true);

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('Menu'),
                        style: TextStyle(
                          fontFamily: 'TT Fors',
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -.6,
                          color: context.txt(const Color(0xFF1A0A2E)),
                        ),
                      ),
                      Text(
                        context.tr('Browse your menu categories'),
                        style: TextStyle(
                          fontFamily: 'TT Fors',
                          fontSize: 12.5,
                          color: context.isDarkUI
                              ? const Color(0xFF9A85B8)
                              : const Color(0xFFAA90C0),
                        ),
                      ),
                    ],
                  ),
                ),
                if (!noCategories && menuAsync.hasValue)
                  Text(
                    '${items.length} ${context.tr('items')}',
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: 12,
                      color: context.sub(const Color(0xFF918A98)),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (noCategories)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            sliver: SliverToBoxAdapter(
              child: MerchantMenuSetupCard(
                isDark: context.isDarkUI,
                onAction: ref.watch(canEditMerchantMenuProvider)
                    ? () {
                        HapticFeedback.selectionClick();
                        ref.read(merchantNavProvider.notifier).state =
                            MerchantNavType.menu;
                      }
                    : null,
              ),
            ),
          )
        else ...[
          SliverToBoxAdapter(
            child: _SearchField(
              controller: _search,
              query: query,
              onChanged: _setSearch,
            ),
          ),
          SliverToBoxAdapter(
            child: _CategoryRow(
              menuAsync: menuAsync,
              selected: searching ? null : selectedCategory,
              allSelected: !searching && selectedCategory == null,
              onSelect: _selectCategory,
              onRetry: () => ref.invalidate(merchantMenuProvider),
            ),
          ),
          if (items.isEmpty && menuAsync.hasValue)
            SliverFillRemaining(
              hasScrollBody: false,
              child: _EmptyItemsState(hasFilter: searching || selectedCategory != null),
            )
          else
            SliverLayoutBuilder(
              builder: (context, c) {
                final w = c.crossAxisExtent;
                final cols = w >= 900 ? 4 : (w >= 600 ? 3 : 2);
                const hp = 16.0;
                const gap = 10.0;
                final cardW = (w - hp * 2 - gap * (cols - 1)) / cols;
                return SliverPadding(
                  padding: const EdgeInsets.fromLTRB(hp, 4, hp, 24),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: gap,
                      crossAxisSpacing: gap,
                      mainAxisExtent: bookCardHeight(
                        cardWidth: cardW,
                        scaler: MediaQuery.textScalerOf(context),
                      ),
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, i) => _BookItemCard(
                        item: items[i],
                        categoryName: _categoryName(menuAsync.value, items[i]),
                        onTap: () => _openItem(items[i]),
                      ),
                      childCount: items.length,
                    ),
                  ),
                );
              },
            ),
        ],
      ],
    );
  }

  static String _categoryName(MenuResponse? menu, MenuItemDto item) {
    final fromItem = item.category?.name;
    if (fromItem != null && fromItem.isNotEmpty) return fromItem;
    for (final c in menu?.categories ?? const <MenuCategoryDto>[]) {
      if (c.id == item.menuCategoryId) return c.name;
    }
    return '';
  }
}

// ─── Search ───────────────────────────────────────────────────────────────────
class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;

  const _SearchField({
    required this.controller,
    required this.query,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final muted = context.sub(const Color(0xFF918A98));
    final border = context.brd(const Color(0xFFE6E1EC));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: SizedBox(
        height: 48,
        child: TextField(
          controller: controller,
          onChanged: onChanged,
          textInputAction: TextInputAction.search,
          style: TextStyle(
            fontFamily: 'TT Fors',
            fontSize: 14,
            color: context.txt(const Color(0xFF302B36)),
          ),
          decoration: InputDecoration(
            hintText: context.tr('Search menu items...'),
            hintStyle: TextStyle(fontFamily: 'TT Fors', fontSize: 14, color: muted),
            filled: true,
            fillColor: context.surf(Colors.white),
            prefixIcon: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: MerchantIcon(MerchantIcons.search, size: 20, color: muted),
            ),
            prefixIconConstraints: const BoxConstraints(minWidth: 48),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: context.tr('Clear search'),
                    icon: MerchantIcon(MerchantIcons.close, size: 18, color: muted),
                    onPressed: () {
                      controller.clear();
                      onChanged('');
                    },
                  ),
            contentPadding: EdgeInsets.zero,
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide(color: border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: const BorderSide(color: kMerchantPurple, width: 1.4),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Categories ───────────────────────────────────────────────────────────────
class _CategoryRow extends StatelessWidget {
  final AsyncValue<MenuResponse?> menuAsync;
  final int? selected;
  final bool allSelected;
  final ValueChanged<int?> onSelect;
  final VoidCallback onRetry;

  const _CategoryRow({
    required this.menuAsync,
    required this.selected,
    required this.allSelected,
    required this.onSelect,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    final scaled = MediaQuery.textScalerOf(context).scale(10.5) * 2.6;
    return SizedBox(
      height: 60 + scaled,
      child: menuAsync.when(
        loading: () => const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(strokeWidth: 2, color: kMerchantPurple),
          ),
        ),
        error: (_, _) => Center(
          child: TextButton(
            onPressed: onRetry,
            child: Text(
              context.tr('Retry'),
              style: TextStyle(
                fontFamily: 'TT Fors',
                color: context.acc(kMerchantPurple),
              ),
            ),
          ),
        ),
        data: (menu) {
          final cats = menu?.categories ?? const <MenuCategoryDto>[];
          return ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              _CategoryChip(
                label: context.tr('All'),
                icon: MerchantIcons.grid,
                isSelected: allSelected,
                onTap: () => onSelect(null),
              ),
              for (final cat in cats)
                _CategoryChip(
                  label: cat.name,
                  icon: MerchantIcons.forCategory(cat.name),
                  imageUrl: cat.imageUrl,
                  isSelected: selected == cat.id,
                  onTap: () => onSelect(selected == cat.id ? null : cat.id),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _CategoryChip extends StatelessWidget {
  final String label;
  final MerchantIconData icon;
  final String? imageUrl;
  final bool isSelected;
  final VoidCallback onTap;

  const _CategoryChip({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
    this.imageUrl,
  });

  @override
  Widget build(BuildContext context) {
    final hasImage = imageUrl != null && imageUrl!.trim().isNotEmpty;
    final fg = isSelected ? Colors.white : context.acc(const Color(0xFF8B6FA8));
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Semantics(
        button: true,
        selected: isSelected,
        label: label,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: SizedBox(
            width: 68,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 48,
                  height: 48,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? kMerchantPurple
                        : context.surf(Colors.white),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: isSelected
                          ? kMerchantPurple
                          : context.brd(const Color(0xFFE6E1EC)),
                    ),
                    boxShadow: isSelected
                        ? [
                            BoxShadow(
                              color: kMerchantPurple.withValues(alpha: .35),
                              blurRadius: 14,
                              offset: const Offset(0, 6),
                              spreadRadius: -2,
                            ),
                          ]
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: hasImage && !isSelected
                      ? MenuImageWidget(
                          source: imageUrl,
                          fit: BoxFit.cover,
                          placeholder: MerchantIcon(icon, size: 24, color: fg),
                        )
                      : MerchantIcon(icon, size: 24, color: fg),
                ),
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: 10.5,
                    height: 1.15,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? context.acc(kMerchantPurple)
                        : context.sub(const Color(0xFF6B6573)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Item card ────────────────────────────────────────────────────────────────
class _BookItemCard extends StatelessWidget {
  final MenuItemDto item;
  final String categoryName;
  final VoidCallback onTap;

  const _BookItemCard({
    required this.item,
    required this.categoryName,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final dark = context.isDarkUI;
    final status = bookItemStatus(item);
    final hasImage = item.imageUrl != null && item.imageUrl!.trim().isNotEmpty;

    return Semantics(
      button: true,
      label: item.name,
      child: Material(
        color: context.surf(Colors.white),
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              // Needs its own fill, or the purple shadow shows through the card.
              color: context.surf(Colors.white),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: context.brd(const Color(0xFFECEAF0)), width: 0.6),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF8B3FC8).withValues(alpha: dark ? .12 : .07),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                  spreadRadius: -2,
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 1 / 0.72,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (hasImage)
                          MenuImageWidget(
                            source: item.imageUrl,
                            fit: BoxFit.cover,
                            placeholder: const _ImagePlaceholder(),
                          )
                        else
                          const _ImagePlaceholder(),
                        if (status != null)
                          Positioned(
                            top: 6,
                            left: 6,
                            child: _StatusBadge(status: status),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: 12.5,
                    height: 1.25,
                    fontWeight: FontWeight.w700,
                    color: context.txt(const Color(0xFF1F1B24)),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  categoryName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: 10.5,
                    height: 1.25,
                    color: context.sub(const Color(0xFF918A98)),
                  ),
                ),
                const Spacer(),
                Row(
                  children: [
                    Expanded(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          '₱${item.price.toStringAsFixed(2)}',
                          maxLines: 1,
                          style: TextStyle(
                            fontFamily: 'TT Fors',
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: context.acc(kMerchantPurple),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: context.surf(const Color(0xFFF1EBFA)),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      alignment: Alignment.center,
                      child: MerchantIcon(
                        MerchantIcons.chevronRight,
                        size: 15,
                        color: context.acc(kMerchantPurple),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder();

  @override
  Widget build(BuildContext context) => Container(
    color: context.surf(const Color(0xFFF1EBFA)),
    alignment: Alignment.center,
    child: MerchantIcon(
      MerchantIcons.utensils,
      size: 30,
      color: context.acc(const Color(0xFF9B70CC)),
      duotone: true,
    ),
  );
}

class _StatusBadge extends StatelessWidget {
  final BookItemStatus status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (status) {
      BookItemStatus.inStock => ('In Stock', kMerchantInStock),
      BookItemStatus.lowStock => ('Low Stock', kMerchantLowStock),
      BookItemStatus.soldOut => ('Sold Out', kMerchantSoldOut),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: .92),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        context.tr(label),
        maxLines: 1,
        style: TextStyle(
          fontFamily: 'TT Fors',
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

// ─── Empty state ──────────────────────────────────────────────────────────────
class _EmptyItemsState extends StatelessWidget {
  final bool hasFilter;
  const _EmptyItemsState({required this.hasFilter});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: context.surf(const Color(0xFFF1EBFA)),
            ),
            alignment: Alignment.center,
            child: MerchantIcon(
              hasFilter ? MerchantIcons.search : MerchantIcons.utensils,
              size: 36,
              color: context.acc(kMerchantPurple),
              duotone: true,
            ),
          ),
          const SizedBox(height: 18),
          Text(
            hasFilter ? context.tr('Nothing found') : context.tr('Menu is empty'),
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: context.txt(const Color(0xFF1A0A2E)),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hasFilter
                ? context.tr('Try searching with different keywords')
                : context.tr('Add items to your menu from the Menu tab.'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 13,
              height: 1.5,
              color: context.sub(const Color(0xFFAA90C0)),
            ),
          ),
        ],
      ),
    ),
  );
}
