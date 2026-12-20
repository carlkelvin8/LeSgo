import 'package:flutter/material.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../common/merchant_icons.dart';

/// Shared shell for the Profile insight cards (Revenue Trend, Top Sellers):
/// a rounded surface with a soft purple shadow and a header with an icon tile.
class MerchantInsightCard extends StatelessWidget {
  final MerchantIconData icon;
  final Color tileColor;
  final Color iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  const MerchantInsightCard({
    super.key,
    required this.icon,
    required this.tileColor,
    required this.iconColor,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final dark = context.isDarkUI;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.surf(Colors.white),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.brd(const Color(0xFFECEAF0)), width: 0.6),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF8B3FC8).withValues(alpha: dark ? 0.16 : 0.08),
            blurRadius: dark ? 22 : 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: tileColor,
                  borderRadius: BorderRadius.circular(11),
                ),
                alignment: Alignment.center,
                child: MerchantIcon(icon, size: 19, color: iconColor, duotone: true),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'TT Fors',
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: context.txt(const Color(0xFF1F1B24)),
                      ),
                    ),
                    if (subtitle != null)
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'TT Fors',
                          fontSize: 11.5,
                          color: context.sub(const Color(0xFF918A98)),
                        ),
                      ),
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 8), trailing!],
            ],
          ),
          child,
        ],
      ),
    );
  }
}
