import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../core/utils/responsive_utils.dart';
import '../../../../provider/main/merchantside/merchant_profile_provider.dart';
import '../../../../provider/main/merchantside/merchant_daily_summary_provider.dart';
import '../../../../../core/services/daily_sales_summary_service.dart';
import '../../../../widgets/widgets.dart';
import '../../../../widgets/main/merchantside/profile/merchant_settings_section.dart';
import '../../../../widgets/main/merchantside/profile/merchant_business_overview.dart';
import '../../../../widgets/main/merchantside/profile/ios/merchant_ios_widgets.dart';
import '../../../../widgets/main/merchantside/analytics/merchant_revenue_chart.dart';
import '../../../../widgets/main/merchantside/analytics/merchant_popular_items_section.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../../../core/utils/api_error_mapper.dart';

class MerchantProfileView extends ConsumerWidget {
  const MerchantProfileView({super.key});

  Widget _buildDailySummaryBanner(WidgetRef ref) {
    final dismissed = ref.watch(merchantDailySummaryDismissedProvider);
    if (dismissed) return const SizedBox.shrink();

    final summaryAsync = ref.watch(merchantDailySummaryProvider);
    return summaryAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, __) => const SizedBox.shrink(),
      data: (data) {
        if (data == null) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: DailySalesSummaryBanner(
            data: data,
            onDismiss: () {
              ref.read(merchantDailySummaryDismissedProvider.notifier).state = true;
              DailySalesSummaryService.markShown();
            },
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final horizontalPadding = ResponsiveUtils.horizontalPadding(context);
    final profileAsync = ref.watch(merchantProfileProvider);

    return profileAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline, size: 48, color: Colors.red),
            const SizedBox(height: 16),
            Text(ApiErrorMapper.message(error, fallbackEn: 'Could not load your profile.', fallbackTl: 'Hindi ma-load ang profile mo.')),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => ref.refresh(merchantProfileProvider),
              child: Text(context.tr('Retry')),
            ),
          ],
        ),
      ),
      data: (profile) {
        if (profile == null) {
          return Center(
            child: Text(context.tr('No merchant profile found. Please contact support.')),
          );
        }

        return ColoredBox(
          color: merchantProfileBg(context),
          child: SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPadding,
            vertical: ResponsiveUtils.spacing(context, 18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDailySummaryBanner(ref),
              const MerchantProfileHeader(),
              const SizedBox(height: 14),
              const MerchantProfileInfoSection(),
              const SizedBox(height: 24),
              const MerchantBusinessOverview(),
              const SizedBox(height: 14),
              const MerchantQuickLinks(),
              const SizedBox(height: 24),
              const MerchantRevenueChart(),
              SizedBox(height: ResponsiveUtils.spacing(context, 12)),
              const MerchantPopularItemsSection(),
              const SizedBox(height: 24),
              const MerchantSettingsSection(),
              const SizedBox(height: 24),
            ],
          ),
          ),
        );
      },
    );
  }
}
