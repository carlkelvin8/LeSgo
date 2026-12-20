import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/utils/merchant_item_inventory_utils.dart';
import '../../../../data/data_source/dto/merchant/menu_item_dto.dart';
import '../../../../data/data_source/merchant_remote_datasource.dart';
import 'merchant_menu_provider.dart';
import 'merchant_profile_provider.dart';

enum MerchantInventoryFilter { all, inStock, lowStock, soldOut }

final merchantInventoryFilterProvider =
    StateProvider<MerchantInventoryFilter>((ref) {
  return MerchantInventoryFilter.all;
});

Future<void> updateMerchantItemStock(
  WidgetRef ref, {
  required MenuItemDto item,
  required int newStock,
}) async {
  final inventory = MenuItemInventory.fromMenuItem(item).copyWith(
    stock: newStock,
    trackStock: true,
    autoHideWhenEmpty: true,
  );

  // Respect the merchant's manual visibility choice. Only auto-hide happens
  // via resolveAvailability when sold out — a manually hidden item must NOT
  // be forced back to available just because stock > 0.
  final liveOnMenu = item.isAvailable;
  final resolvedAvailability = inventory.resolveAvailability(
    liveOnMenu: liveOnMenu,
  );

  final options = mergeInventoryIntoOptions(item.options, inventory);

  final dataSource = ref.read(merchantDataSourceProvider);
  await dataSource.updateMenuItem(
    item.id,
    UpdateMenuItemRequest(
      isAvailable: resolvedAvailability,
      stockCount: inventory.trackStock ? newStock : null,
      options: options,
    ),
  );

  ref.invalidate(merchantMenuProvider);
  ref.invalidate(merchantMenuItemsProvider);
}

List<MenuItemDto> filterMenuItemsByInventory(
  List<MenuItemDto> items,
  MerchantInventoryFilter filter,
) {
  if (filter == MerchantInventoryFilter.all) return items;

  return items.where((item) {
    final inventory = MenuItemInventory.fromMenuItem(item);
    switch (filter) {
      case MerchantInventoryFilter.inStock:
        return !inventory.trackStock ||
            (inventory.stock != null && inventory.stock! > 5);
      case MerchantInventoryFilter.lowStock:
        return inventory.isLowStock;
      case MerchantInventoryFilter.soldOut:
        return inventory.isSoldOut || !item.isAvailable;
      case MerchantInventoryFilter.all:
        return true;
    }
  }).toList();
}

/// Item count for every inventory filter, using the same rules as
/// [filterMenuItemsByInventory] so a chip's number matches its list.
Map<MerchantInventoryFilter, int> countMenuItemsByInventory(
  List<MenuItemDto> items,
) {
  return {
    for (final f in MerchantInventoryFilter.values)
      f: filterMenuItemsByInventory(items, f).length,
  };
}

/// Items whose name or description contains [query] (case-insensitive).
/// An empty query returns [items] unchanged.
List<MenuItemDto> searchMenuItems(List<MenuItemDto> items, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return items;
  return items.where((item) {
    return item.name.toLowerCase().contains(q) ||
        (item.description ?? '').toLowerCase().contains(q);
  }).toList();
}
