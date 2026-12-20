import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../core/constants/routers/app_router.dart';
import '../../../../../core/constants/routers/main/main_routes.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/merchant_format_utils.dart';
import '../../../../provider/main/merchantside/merchant_analytics_provider.dart';
import '../../../../provider/main/merchantside/merchant_profile_provider.dart';
import '../../../../provider/main/merchantside/merchant_reviews_provider.dart';
import '../../../common/merchant_icons.dart';
import 'ios/merchant_ios_widgets.dart';

/// This week's orders, sales and cancel rate, from the same analytics the
/// Analytics screen uses. Tapping opens that screen.
class MerchantBusinessOverview extends ConsumerWidget {
  const MerchantBusinessOverview({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(merchantWeekAnalyticsPreviewProvider);
    final data = summary.value;

    final orders = data == null ? '—' : '${data.totalOrders}';
    final sales = data == null ? '—' : formatMerchantPeso(data.totalRevenue);
    final cancel = data == null
        ? '—'
        : '${data.cancellationRate.toStringAsFixed(data.cancellationRate % 1 == 0 ? 0 : 1)}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MerchantSectionTitle(
          context.tr('Business Overview'),
          trailing: Text(
            context.tr('This Week'),
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: context.acc(kMerchantProfilePurple),
            ),
          ),
        ),
        Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => AppRouter.push(context, MainRoutes.merchantAnalytics),
            child: MerchantGroupCard(
              padding: const EdgeInsets.symmetric(vertical: 14),
              children: [
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _Stat(
                        icon: MerchantIcons.bag,
                        label: context.tr('Total Orders'),
                        value: orders,
                      ),
                      _divider(context),
                      _Stat(
                        icon: MerchantIcons.coins,
                        label: context.tr('Total Sales'),
                        value: sales,
                      ),
                      _divider(context),
                      _Stat(
                        icon: MerchantIcons.xCircle,
                        label: context.tr('Cancel Rate'),
                        value: cancel,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _divider(BuildContext context) => Container(
    width: 0.6,
    margin: const EdgeInsets.symmetric(vertical: 4),
    color: context.brd(const Color(0xFFECEAF0)),
  );
}

class _Stat extends StatelessWidget {
  final MerchantIconData icon;
  final String label;
  final String value;

  const _Stat({required this.icon, required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Expanded(
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: context.surf(const Color(0xFFF1EBFA)),
              borderRadius: BorderRadius.circular(11),
            ),
            alignment: Alignment.center,
            child: MerchantIcon(
              icon,
              size: 19,
              color: context.acc(kMerchantProfilePurple),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: 13,
              color: context.sub(const Color(0xFF8E8A94)),
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                fontFamily: 'TT Fors',
                fontSize: 24,
                fontWeight: FontWeight.w800,
                color: context.txt(const Color(0xFF1C1B1F)),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Sales Reports and Customer Reviews, side by side.
class MerchantQuickLinks extends ConsumerWidget {
  const MerchantQuickLinks({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(merchantProfileProvider).value;
    final reviews = ref.watch(merchantReviewsDashboardProvider);
    final rating = reviews.maybeWhen(
      data: (d) => d.statistics.averageRating,
      orElse: () => profile?.rating ?? 0,
    );
    final total = reviews.maybeWhen(
      data: (d) => d.statistics.totalReviews,
      orElse: () => profile?.totalReviews ?? 0,
    );

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _LinkCard(
              icon: MerchantIcons.barChart,
              iconColor: kMerchantProfilePurple,
              tint: const Color(0xFFF1EBFA),
              title: context.tr('Sales Reports'),
              subtitle: context.tr('Download CSV or PDF'),
              onTap: () =>
                  AppRouter.push(context, MainRoutes.merchantSalesReport),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _LinkCard(
              icon: MerchantIcons.star,
              iconColor: const Color(0xFFF59E0B),
              tint: const Color(0xFFFFF4DF),
              title: context.tr('Customer Reviews'),
              subtitle: '${rating.toStringAsFixed(1)} · $total ${context.tr('reviews')}',
              onTap: () => AppRouter.push(context, MainRoutes.merchantReviews),
            ),
          ),
        ],
      ),
    );
  }
}

class _LinkCard extends StatelessWidget {
  final MerchantIconData icon;
  final Color iconColor;
  final Color tint;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _LinkCard({
    required this.icon,
    required this.iconColor,
    required this.tint,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.transparent,
    child: InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: MerchantGroupCard(
        padding: const EdgeInsets.all(14),
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: context.surf(tint),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: MerchantIcon(icon, size: 21, color: iconColor),
                  ),
                  const Spacer(),
                  MerchantIcon(
                    MerchantIcons.chevronRight,
                    size: 18,
                    color: context.sub(const Color(0xFF8E8A94)),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: context.txt(const Color(0xFF1C1B1F)),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'TT Fors',
                  fontSize: 13,
                  color: context.sub(const Color(0xFF8E8A94)),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}
