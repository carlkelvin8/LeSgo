import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/merchant_item_inventory_utils.dart';
import '../../../../../data/data_source/dto/merchant/menu_item_dto.dart';
import '../../../common/menu_image_widget.dart';
import '../../../common/merchant_icons.dart';

const Color kMerchantPurple = Color(0xFF5F2D82);
const Color kMerchantInStock = Color(0xFF16A34A);
const Color kMerchantLowStock = Color(0xFFD97706);
const Color kMerchantSoldOut = Color(0xFF6B7280);

/// Card heights are fixed per text scale so the grid stays uniform. Keep these
/// in sync with the layout in [MerchantMenuGridCard.build].
const double kMerchantMenuCardImageRatio = 1.15;

double merchantMenuCardHeight({
  required double cardWidth,
  required bool canEdit,
  required TextScaler textScaler,
  bool reserveStockRow = true,
}) {
  final image = cardWidth / kMerchantMenuCardImageRatio;
  // Name (2 lines) and price grow with the user's font size; the stock row and
  // the action buttons have fixed heights.
  final text = textScaler.scale(13) * 1.25 * 2 + 4 + textScaler.scale(15) * 1.2;
  final stock = reserveStockRow ? kMerchantStockRowHeight + 6 : 0;
  final actions = canEdit ? 6 + stock + 40 : 0;
  // 18 = vertical padding of the content area, 4 = rounding slack.
  return image + 18 + text + actions + 4;
}

const double kMerchantStockRowHeight = 28;

enum _Status { inStock, lowStock, soldOut, hidden }

_Status _statusOf(MenuItemDto item) {
  final inv = MenuItemInventory.fromMenuItem(item);
  if (inv.isSoldOut) return _Status.soldOut;
  if (!item.isAvailable) {
    return inv.trackStock ? _Status.soldOut : _Status.hidden;
  }
  if (inv.isLowStock) return _Status.lowStock;
  return _Status.inStock;
}

/// A merchant's menu item in the two-column grid: image with status pill,
/// name, price and Edit / Copy / Delete actions. Merchant-only; it has no
/// purchasing controls.
class MerchantMenuGridCard extends StatelessWidget {
  final MenuItemDto item;
  final bool canEdit;

  /// Keep a row for the stock +/- controls. The grid turns this off when no
  /// item in view tracks stock, so untracked cards don't carry dead space.
  final bool reserveStockRow;
  final Widget? stockControls;
  final VoidCallback onEdit;
  final VoidCallback onCopy;
  final VoidCallback onDelete;

  const MerchantMenuGridCard({
    super.key,
    required this.item,
    required this.canEdit,
    required this.onEdit,
    required this.onCopy,
    required this.onDelete,
    this.stockControls,
    this.reserveStockRow = true,
  });

  @override
  Widget build(BuildContext context) {
    final purple = context.acc(kMerchantPurple);
    final tracked = MenuItemInventory.fromMenuItem(item).trackStock;

    return Material(
      color: context.surf(Colors.white),
      elevation: 1.5,
      shadowColor: Colors.black.withValues(alpha: 0.10),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: context.brd(const Color(0xFFECEAF0))),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: canEdit
            ? () {
                HapticFeedback.selectionClick();
                onEdit();
              }
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: kMerchantMenuCardImageRatio,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _image(context),
                  Positioned(
                    top: 8,
                    left: 8,
                    child: _StatusPill(status: _statusOf(item)),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'TT Fors',
                        fontSize: 13,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: context.txt(const Color(0xFF302B36)),
                      ),
                    ),
                    const SizedBox(height: 4),
                    // One line always: shrink instead of wrapping a long price.
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        '₱${item.price.toStringAsFixed(2)}',
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'TT Fors',
                          fontSize: 15,
                          height: 1.2,
                          fontWeight: FontWeight.w800,
                          color: purple,
                        ),
                      ),
                    ),
                    if (canEdit) ...[
                      const Spacer(),
                      if (reserveStockRow) ...[
                        SizedBox(
                          height: kMerchantStockRowHeight,
                          child: tracked && stockControls != null
                              ? Align(
                                  alignment: Alignment.centerLeft,
                                  child: stockControls,
                                )
                              : null,
                        ),
                        const SizedBox(height: 6),
                      ],
                      Row(
                        children: [
                          Expanded(
                            child: _ActionButton(
                              tooltip: context.tr('Edit'),
                              icon: MerchantIcons.edit,
                              color: kMerchantPurple,
                              onTap: onEdit,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _ActionButton(
                              tooltip: context.tr('Copy'),
                              icon: MerchantIcons.copy,
                              color: kMerchantPurple,
                              onTap: onCopy,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _ActionButton(
                              tooltip: context.tr('Delete'),
                              icon: MerchantIcons.trash,
                              color: const Color(0xFFDC2626),
                              onTap: onDelete,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _image(BuildContext context) {
    final placeholder = Container(
      color: context.surf(const Color(0xFFF5F4F7)),
      alignment: Alignment.center,
      child: MerchantIcon(
        MerchantIcons.utensils,
        color: context.sub(const Color(0xFFA49BAE)),
        size: 36,
      ),
    );
    final url = item.imageUrl;
    if (url == null || url.isEmpty) return placeholder;
    return MenuImageWidget(
      source: url,
      fit: BoxFit.cover,
      placeholder: placeholder,
    );
  }
}

class _StatusPill extends StatelessWidget {
  final _Status status;
  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final (label, color, bg) = switch (status) {
      _Status.inStock => (
        context.tr('In Stock'),
        kMerchantInStock,
        const Color(0xFFE8F5E9),
      ),
      _Status.lowStock => (
        context.tr('Low Stock'),
        kMerchantLowStock,
        const Color(0xFFFFF3E0),
      ),
      _Status.soldOut => (
        context.tr('Sold Out'),
        kMerchantSoldOut,
        const Color(0xFFF1F1F3),
      ),
      _Status.hidden => (
        context.tr('Hidden'),
        kMerchantSoldOut,
        const Color(0xFFF1F1F3),
      ),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontFamily: 'TT Fors',
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final String tooltip;
  final MerchantIconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ActionButton({
    required this.tooltip,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = color == kMerchantPurple ? context.acc(color) : color;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: fg.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            HapticFeedback.selectionClick();
            onTap();
          },
          child: SizedBox(
            height: 40,
            child: Center(child: MerchantIcon(icon, size: 20, color: fg)),
          ),
        ),
      ),
    );
  }
}
