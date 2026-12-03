import 'package:flutter/material.dart';
import '../../../../core/utils/app_localization.dart';
import '../../common/merchant_icons.dart';

/// Compact extended "Add Item" button for the merchant Menu tab.
class MerchantMenuAddFab extends StatelessWidget {
  final VoidCallback onPressed;

  const MerchantMenuAddFab({super.key, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton.extended(
      onPressed: onPressed,
      elevation: 2,
      highlightElevation: 3,
      backgroundColor: const Color(0xFF5F2D82),
      foregroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      icon: const MerchantIcon(MerchantIcons.plus, size: 22, color: Colors.white, strokeWidth: 2),
      label: Text(
        context.tr('Add Item'),
        style: const TextStyle(
          fontFamily: 'TT Fors',
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
