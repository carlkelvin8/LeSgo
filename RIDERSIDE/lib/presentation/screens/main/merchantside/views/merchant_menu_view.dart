import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/utils/api_error_mapper.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/merchant_item_inventory_utils.dart';
import '../../../../../core/utils/screen_auto_refresh.dart';
import '../../../../../core/utils/snackbar_utils.dart';
import '../../../../../data/data_source/dto/merchant/menu_item_dto.dart';
import '../../../../../data/data_source/merchant_remote_datasource.dart';
import '../../../../mixins/auto_refresh_mixin.dart';
import '../../../../provider/main/merchantside/merchant_inventory_provider.dart';
import '../../../../provider/main/merchantside/merchant_menu_provider.dart';
import '../../../../provider/main/merchantside/merchant_nav_provider.dart';
import '../../../../widgets/common/merchant_icons.dart';
import '../../../../widgets/main/merchantside/menu/merchant_low_stock_banner.dart';
import '../../../../widgets/main/merchantside/menu/merchant_menu_item_actions.dart';
import '../../../../widgets/main/merchantside/menu/merchant_menu_grid_card.dart';
import '../../../../widgets/main/merchantside/menu/merchant_menu_item_duplicate.dart';
import '../../../../widgets/main/merchantside/menu/merchant_menu_setup_card.dart';
import '../../../../widgets/main/merchantside/menu/merchant_menu_stock_controls.dart';
import '../merchant_menu_add_category_screen.dart';
import '../merchant_menu_edit_item_screen.dart';

class MerchantMenuView extends ConsumerStatefulWidget {
  const MerchantMenuView({super.key});

  @override
  ConsumerState<MerchantMenuView> createState() => _MerchantMenuViewState();
}

class _MerchantMenuViewState extends ConsumerState<MerchantMenuView>
    with WidgetsBindingObserver, AutoRefreshMixin {
  @override
  Duration get autoRefreshInterval => kScreenAutoRefreshInterval;

  @override
  void onAutoRefresh() =>
      refreshMerchantScreen(ref, MerchantNavType.menu, silent: true);

  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshMenu() async {
    ref.invalidate(merchantMenuProvider);
    ref.invalidate(merchantMenuItemsProvider);
    await ref.read(merchantMenuProvider.future);
  }

  String _categoryName(List<MenuCategoryDto> cats, int? id) {
    for (final c in cats) {
      if (c.id == id) return c.name;
    }
    return 'Unknown';
  }

  MenuCategoryDto? _categoryById(List<MenuCategoryDto> cats, int? id) {
    if (id == null) return null;
    for (final c in cats) {
      if (c.id == id) return c;
    }
    return null;
  }

  void _setSearch(String query) {
    ref.read(merchantMenuSearchQueryProvider.notifier).state = query;
  }

  void _selectCategory(int? id) {
    HapticFeedback.selectionClick();
    ref.read(selectedCategoryProvider.notifier).state = id;
    _searchController.clear();
    _setSearch('');
  }

  Future<void> _openAddCategory() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const MerchantMenuAddCategoryScreen()),
    );
    if (!mounted) return;
    await _refreshMenu();
  }

  Future<void> _openEditCategory(MenuCategoryDto category) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            MerchantMenuAddCategoryScreen(editingCategory: category),
      ),
    );
    if (!mounted) return;
    await _refreshMenu();
  }

  Future<void> _showFilterSheet(
    Map<MerchantInventoryFilter, int> counts,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: context.surf(Colors.white),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) => Consumer(
        builder: (_, ref, _) {
          final selected = ref.watch(merchantInventoryFilterProvider);
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr('Filter by stock'),
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: context.txt(const Color(0xFF302B36)),
                    ),
                  ),
                  const SizedBox(height: 8),
                  for (final spec in _filterSpecs)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      minVerticalPadding: 0,
                      leading: MerchantIcon(spec.icon, color: spec.color, size: 22),
                      title: Text(
                        context.tr(spec.label),
                        style: const TextStyle(
                          fontFamily: 'TT Fors',
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      trailing: selected == spec.filter
                          ? MerchantIcon(
                              MerchantIcons.check,
                              size: 22,
                              color: context.acc(kMerchantPurple),
                            )
                          : Text(
                              '${counts[spec.filter] ?? 0}',
                              style: TextStyle(
                                fontFamily: 'TT Fors',
                                color: context.sub(const Color(0xFF918A98)),
                              ),
                            ),
                      onTap: () {
                        ref.read(merchantInventoryFilterProvider.notifier).state =
                            spec.filter;
                        Navigator.pop(sheetContext);
                      },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final menuAsync = ref.watch(merchantMenuProvider);
    final selectedCategory = ref.watch(selectedCategoryProvider);
    final inventoryFilter = ref.watch(merchantInventoryFilterProvider);
    final searchQuery = ref.watch(merchantMenuSearchQueryProvider);
    final canEdit = ref.watch(canEditMerchantMenuProvider);
    final menu = menuAsync.value;

    final allItems = <MenuItemDto>[
      if (menu != null)
        for (final cat in menu.categories) ...?cat.availableItems,
    ];
    // Searching looks across every category, as the category chips show.
    final scoped = searchQuery.trim().isNotEmpty
        ? searchMenuItems(allItems, searchQuery)
        : selectedCategory == null
        ? allItems
        : allItems.where((i) => i.menuCategoryId == selectedCategory).toList();
    final counts = countMenuItemsByInventory(scoped);

    final hasNoCategories =
        menuAsync.hasValue && (menu == null || menu.categories.isEmpty);

    return RefreshIndicator(
      color: kMerchantPurple,
      backgroundColor: context.surf(Colors.white),
      onRefresh: _refreshMenu,
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: _Header(
              canEdit: canEdit,
              category: menu == null
                  ? null
                  : _categoryById(menu.categories, selectedCategory),
              onEditCategory: _openEditCategory,
            ),
          ),
          SliverToBoxAdapter(
            child: _SearchRow(
              controller: _searchController,
              query: searchQuery,
              onChanged: _setSearch,
              filterActive: inventoryFilter != MerchantInventoryFilter.all,
              onFilter: () => _showFilterSheet(counts),
            ),
          ),
          if (hasNoCategories)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              sliver: SliverToBoxAdapter(
                child: MerchantMenuSetupCard(
                  isDark: context.isDarkUI,
                  actionLabel: context.tr('Add category'),
                  onAction: canEdit
                      ? () {
                          HapticFeedback.selectionClick();
                          _openAddCategory();
                        }
                      : null,
                ),
              ),
            )
          else ...[
            SliverToBoxAdapter(
              child: _CategoryRow(
                menuAsync: menuAsync,
                selected: searchQuery.trim().isEmpty ? selectedCategory : null,
                allSelected:
                    selectedCategory == null && searchQuery.trim().isEmpty,
                canEdit: canEdit,
                onSelect: _selectCategory,
                onAdd: _openAddCategory,
                onRetry: () => ref.invalidate(merchantMenuProvider),
              ),
            ),
            const SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: 16),
              sliver: SliverToBoxAdapter(child: MerchantLowStockBanner()),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.tr('FOOD MENU'),
                      style: TextStyle(
                        fontFamily: 'TT Fors',
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: context.acc(kMerchantPurple),
                      ),
                    ),
                    const SizedBox(height: 10),
                    _InventoryFilterRow(
                      selected: inventoryFilter,
                      counts: counts,
                      onChanged: (f) {
                        HapticFeedback.selectionClick();
                        ref
                                .read(merchantInventoryFilterProvider.notifier)
                                .state =
                            f;
                      },
                    ),
                  ],
                ),
              ),
            ),
            _buildItems(
              menuAsync: menuAsync,
              scoped: scoped,
              inventoryFilter: inventoryFilter,
              searchQuery: searchQuery,
              selectedCategory: selectedCategory,
              canEdit: canEdit,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildItems({
    required AsyncValue<MenuResponse?> menuAsync,
    required List<MenuItemDto> scoped,
    required MerchantInventoryFilter inventoryFilter,
    required String searchQuery,
    required int? selectedCategory,
    required bool canEdit,
  }) {
    final menu = menuAsync.value;

    if (menuAsync.hasError && menu == null) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: _ErrorState(
          error: ApiErrorMapper.message(menuAsync.error!),
          onRetry: _refreshMenu,
        ),
      );
    }
    if (menuAsync.isLoading && menu == null) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: Center(
          child: CircularProgressIndicator(color: kMerchantPurple),
        ),
      );
    }
    if (menu == null) {
      return const SliverFillRemaining(
        hasScrollBody: false,
        child: _EmptyState(hasFilter: false),
      );
    }

    final filtered = filterMenuItemsByInventory(scoped, inventoryFilter);
    if (filtered.isEmpty) {
      return SliverFillRemaining(
        hasScrollBody: false,
        child: _EmptyState(
          hasFilter:
              selectedCategory != null ||
              inventoryFilter != MerchantInventoryFilter.all ||
              searchQuery.isNotEmpty,
          searchQuery: searchQuery,
        ),
      );
    }

    final width = MediaQuery.sizeOf(context).width;
    const gap = 12.0;
    final cardWidth = (width - 32 - gap) / 2;
    final anyTracked = filtered.any(
      (i) => MenuItemInventory.fromMenuItem(i).trackStock,
    );

    return SliverPadding(
      // Clear the Add Item button that floats over the bottom-right corner.
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 88),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          mainAxisExtent: merchantMenuCardHeight(
            cardWidth: cardWidth,
            canEdit: canEdit,
            textScaler: MediaQuery.textScalerOf(context),
            reserveStockRow: anyTracked,
          ),
        ),
        delegate: SliverChildBuilderDelegate((ctx, i) {
          final item = filtered[i];
          final catName = _categoryName(menu.categories, item.menuCategoryId);
          return MerchantMenuGridCard(
            key: ValueKey(item.id),
            item: item,
            canEdit: canEdit,
            reserveStockRow: anyTracked,
            stockControls: MerchantMenuStockControls(
              item: item,
              onStockChanged: (s) async {
                try {
                  await updateMerchantItemStock(ref, item: item, newStock: s);
                  await _refreshMenu();
                } catch (e) {
                  if (ctx.mounted) {
                    SnackBarUtils.showError(ctx, ApiErrorMapper.message(e));
                  }
                }
              },
            ),
            onEdit: () async {
              await Navigator.push(
                ctx,
                MaterialPageRoute(
                  builder: (_) => MerchantMenuEditItemScreen(
                    initialItem: menuItemToEditFormMap(
                      item,
                      categoryName: catName,
                      encodeOptions: jsonEncode,
                    ),
                  ),
                ),
              );
              if (!mounted) return;
              await _refreshMenu();
            },
            onDelete: () => confirmAndDeleteMerchantMenuItem(
              ctx,
              ref,
              itemId: item.id,
              itemName: item.name,
            ),
            onCopy: () async {
              await duplicateMerchantMenuItem(ctx, ref, item: item);
              if (!mounted) return;
              await _refreshMenu();
            },
          );
        }, childCount: filtered.length),
      ),
    );
  }
}

// ─── Header ──────────────────────────────────────────────────────────────────
class _Header extends StatelessWidget {
  final bool canEdit;
  final MenuCategoryDto? category;
  final ValueChanged<MenuCategoryDto> onEditCategory;

  const _Header({
    required this.canEdit,
    required this.category,
    required this.onEditCategory,
  });

  @override
  Widget build(BuildContext context) {
    final cat = category;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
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
                    height: 1.15,
                    fontWeight: FontWeight.w800,
                    color: context.txt(const Color(0xFF25232B)),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  context.tr(
                    canEdit ? 'Manage your food items' : 'Your store menu',
                  ),
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: 14,
                    color: context.sub(const Color(0xFF89858E)),
                  ),
                ),
              ],
            ),
          ),
          if (cat != null && canEdit)
            TextButton.icon(
              onPressed: () => onEditCategory(cat),
              style: TextButton.styleFrom(
                foregroundColor: context.acc(kMerchantPurple),
                backgroundColor: kMerchantPurple.withValues(alpha: 0.08),
                minimumSize: const Size(0, 40),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              icon: const MerchantIcon(MerchantIcons.edit, size: 16),
              label: Text(
                context.tr('Edit category'),
                style: const TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ─── Search + filter button ──────────────────────────────────────────────────
class _SearchRow extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final bool filterActive;
  final VoidCallback onFilter;

  const _SearchRow({
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.filterActive,
    required this.onFilter,
  });

  @override
  Widget build(BuildContext context) {
    final muted = context.sub(const Color(0xFF918A98));
    final border = context.brd(const Color(0xFFECEAF0));
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        children: [
          Expanded(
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
                  hintStyle: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: 14,
                    color: muted,
                  ),
                  filled: true,
                  fillColor: context.surf(const Color(0xFFF5F4F7)),
                  prefixIcon: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: MerchantIcon(
                      MerchantIcons.search,
                      size: 20,
                      color: muted,
                    ),
                  ),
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
                    borderSide: const BorderSide(color: kMerchantPurple),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Tooltip(
            message: context.tr('Filter by stock'),
            child: Material(
              color: kMerchantPurple.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onFilter,
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      MerchantIcon(
                        MerchantIcons.filter,
                        size: 22,
                        color: context.acc(kMerchantPurple),
                      ),
                      if (filterActive)
                        const Positioned(
                          top: 10,
                          right: 10,
                          child: _Dot(color: kMerchantPurple, size: 8),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Category row ────────────────────────────────────────────────────────────
class _CategoryRow extends StatelessWidget {
  final AsyncValue<MenuResponse?> menuAsync;
  final int? selected;
  final bool allSelected;
  final bool canEdit;
  final ValueChanged<int?> onSelect;
  final VoidCallback onAdd;
  final VoidCallback onRetry;

  const _CategoryRow({
    required this.menuAsync,
    required this.selected,
    required this.allSelected,
    required this.canEdit,
    required this.onSelect,
    required this.onAdd,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 72,
      child: menuAsync.when(
        loading: () => const Center(
          child: SizedBox(
            width: 22,
            height: 22,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: kMerchantPurple,
            ),
          ),
        ),
        error: (_, _) => Center(
          child: TextButton.icon(
            onPressed: onRetry,
            icon: Icon(
              Icons.refresh_rounded,
              color: context.acc(kMerchantPurple),
            ),
            label: Text(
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
                  isSelected: selected == cat.id,
                  onTap: () => onSelect(cat.id),
                ),
              if (canEdit)
                _CategoryChip(
                  label: context.tr('Add category'),
                  icon: MerchantIcons.plus,
                  isSelected: false,
                  onTap: onAdd,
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
  final bool isSelected;
  final VoidCallback onTap;

  const _CategoryChip({
    required this.label,
    required this.icon,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = isSelected
        ? Colors.white
        : context.txt(const Color(0xFF302B36));
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        button: true,
        selected: isSelected,
        label: label,
        child: Material(
          color: isSelected
              ? kMerchantPurple
              : context.surf(const Color(0xFFF5F4F7)),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minWidth: 72, maxWidth: 112),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isSelected
                      ? kMerchantPurple
                      : context.brd(const Color(0xFFECEAF0)),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  MerchantIcon(icon, size: 24, color: fg),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ─── Inventory filter chips ──────────────────────────────────────────────────
class _FilterSpec {
  final MerchantInventoryFilter filter;
  final String label;
  final Color color;
  final MerchantIconData icon;
  const _FilterSpec(this.filter, this.label, this.color, this.icon);
}

const _filterSpecs = [
  _FilterSpec(MerchantInventoryFilter.all, 'All', kMerchantPurple, MerchantIcons.grid),
  _FilterSpec(MerchantInventoryFilter.inStock, 'In Stock', kMerchantInStock, MerchantIcons.inStock),
  _FilterSpec(MerchantInventoryFilter.lowStock, 'Low Stock', kMerchantLowStock, MerchantIcons.lowStock),
  _FilterSpec(MerchantInventoryFilter.soldOut, 'Sold Out', kMerchantSoldOut, MerchantIcons.soldOut),
];

class _InventoryFilterRow extends StatelessWidget {
  final MerchantInventoryFilter selected;
  final Map<MerchantInventoryFilter, int> counts;
  final ValueChanged<MerchantInventoryFilter> onChanged;

  const _InventoryFilterRow({
    required this.selected,
    required this.counts,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final spec in _filterSpecs)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _FilterChip(
                label: '${context.tr(spec.label)} (${counts[spec.filter] ?? 0})',
                icon: spec.icon,
                color: spec.color,
                isSelected: selected == spec.filter,
                onTap: () => onChanged(spec.filter),
              ),
            ),
        ],
      ),
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final MerchantIconData icon;
  final Color color;
  final bool isSelected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.icon,
    required this.color,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = isSelected
        ? Colors.white
        : context.txt(const Color(0xFF302B36));
    return Semantics(
      button: true,
      selected: isSelected,
      child: Material(
        color: isSelected ? kMerchantPurple : context.surf(Colors.white),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isSelected
                    ? kMerchantPurple
                    : context.brd(const Color(0xFFECEAF0)),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                MerchantIcon(
                  icon,
                  size: 16,
                  color: isSelected ? Colors.white : color,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: fg,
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

class _Dot extends StatelessWidget {
  final Color color;
  final double size;
  const _Dot({required this.color, this.size = 9});

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

// ─── Empty + error states ────────────────────────────────────────────────────
class _EmptyState extends StatelessWidget {
  final bool hasFilter;
  final String searchQuery;

  const _EmptyState({required this.hasFilter, this.searchQuery = ''});

  @override
  Widget build(BuildContext context) {
    final searching = searchQuery.isNotEmpty;
    final muted = context.sub(const Color(0xFF918A98));
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: kMerchantPurple.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Center(
                child: MerchantIcon(
                  searching ? MerchantIcons.search : MerchantIcons.utensils,
                  size: 32,
                  color: context.acc(kMerchantPurple),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              context.tr(
                searching
                    ? 'No items found'
                    : (hasFilter ? 'Nothing found' : 'Menu is empty'),
              ),
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: context.txt(const Color(0xFF1A0A2E)),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.tr(
                searching
                    ? 'Try searching with different keywords'
                    : (hasFilter
                          ? 'No items match this filter.'
                          : 'Tap Add Item to add your first menu item.'),
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: 13,
                height: 1.5,
                color: muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String error;
  final VoidCallback onRetry;

  const _ErrorState({required this.error, required this.onRetry});

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
            ),
            child: const Icon(
              Icons.wifi_off_rounded,
              color: Colors.red,
              size: 26,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            error,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 13,
              color: Colors.red,
            ),
          ),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: onRetry,
            style: FilledButton.styleFrom(
              backgroundColor: kMerchantPurple,
              minimumSize: const Size(0, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(
              context.tr('Retry'),
              style: const TextStyle(fontFamily: 'TT Fors'),
            ),
          ),
        ],
      ),
    ),
  );
}
