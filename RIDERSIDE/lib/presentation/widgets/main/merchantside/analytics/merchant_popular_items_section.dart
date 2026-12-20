import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/merchant_format_utils.dart';
import '../../../../provider/main/merchantside/merchant_analytics_provider.dart';
import '../../../common/merchant_icons.dart';
import 'merchant_insight_card.dart';

/// The five most ordered items, each with its rank, units sold, revenue and a
/// bar sized against the best seller.
class MerchantPopularItemsSection extends ConsumerWidget {
  const MerchantPopularItemsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final analyticsAsync = ref.watch(merchantAnalyticsSummaryProvider);

    return analyticsAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (summary) {
        final items = summary.topItems.take(5).toList();
        if (items.isEmpty) return const SizedBox.shrink();
        final best = items.fold<int>(
          0,
          (m, e) => e.quantitySold > m ? e.quantitySold : m,
        );

        return MerchantInsightCard(
          icon: MerchantIcons.flame,
          tileColor: context.isDarkUI
              ? const Color(0xFF3A2410)
              : const Color(0xFFFFF1E3),
          iconColor: context.isDarkUI
              ? const Color(0xFFFF9A4D)
              : const Color(0xFFF26B00),
          title: context.tr('Top Sellers'),
          subtitle: context.tr('Most ordered items'),
          child: Column(
            children: [
              const SizedBox(height: 14),
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                _SellerRow(rank: i + 1, item: items[i], best: best),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _SellerRow extends StatelessWidget {
  final int rank;
  final MerchantTopItem item;
  final int best;

  const _SellerRow({required this.rank, required this.item, required this.best});

  (Color, Color) _rankColors(BuildContext context) {
    final dark = context.isDarkUI;
    switch (rank) {
      case 1:
        return dark
            ? (const Color(0xFF3A2E10), const Color(0xFFFFC94D))
            : (const Color(0xFFFFF3D6), const Color(0xFFA56A00));
      case 2:
        return dark
            ? (const Color(0xFF262C31), const Color(0xFFA9BCC6))
            : (const Color(0xFFECEFF2), const Color(0xFF546E7A));
      case 3:
        return dark
            ? (const Color(0xFF3A1D14), const Color(0xFFFF8C66))
            : (const Color(0xFFFBE9E3), const Color(0xFFA33A1A));
      default:
        return (
          context.surf(const Color(0xFFF1EBFA)),
          context.acc(const Color(0xFF6B2FB0)),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final (bg, fg) = _rankColors(context);
    final accent = context.acc(const Color(0xFF6B2FB0));
    final fraction = best <= 0 ? 0.0 : (item.quantitySold / best).clamp(0.0, 1.0);

    return Row(
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          alignment: Alignment.center,
          child: Text(
            '$rank',
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: 'TT Fors',
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: context.txt(const Color(0xFF1F1B24)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${item.quantitySold} ${context.tr('sold')}',
                    maxLines: 1,
                    style: TextStyle(
                      fontFamily: 'TT Fors',
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: Stack(
                        children: [
                          Container(
                            height: 6,
                            color: context.surf(const Color(0xFFF1EBFA)),
                          ),
                          FractionallySizedBox(
                            widthFactor: fraction,
                            child: Container(
                              height: 6,
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [Color(0xFF8B4FDC), Color(0xFF5F2D82)],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 96),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(
                        formatMerchantPeso(item.revenue),
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily: 'TT Fors',
                          fontSize: 11.5,
                          color: context.sub(const Color(0xFF918A98)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
