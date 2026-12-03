import '../../../../provider/auth/rider_auth_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/material.dart';

import '../../../../../core/constants/routers/app_router.dart';
import '../../../../../core/constants/routers/main/main_routes.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../provider/theme_provider.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../global/confirm_dialog.dart';
import '../../../common/merchant_icons.dart';
import 'ios/merchant_ios_widgets.dart';

/// Asks to confirm, then signs the merchant out.
void showMerchantLogoutDialog(BuildContext context, WidgetRef ref) {
  showConfirmDialog(
    context: context,
    title: context.tr('Logout'),
    message: context.tr('Are you sure you want to logout?'),
    confirmLabel: context.tr('Logout'),
    onConfirm: () async {
      await ref.read(riderAuthProvider.notifier).logout(ref);
    },
  );
}

/// Settings & Support as an iOS-style grouped list with coloured icon tiles.
class MerchantSettingsSection extends ConsumerWidget {
  const MerchantSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isStaff = ref.watch(riderAuthProvider).user?.isStaff == true;

    Widget link(
      MerchantIconData icon,
      Color color,
      String label,
      String route, {
      bool destructive = false,
    }) => MerchantGroupRow(
      icon: icon,
      tileColor: color,
      title: label,
      showChevron: true,
      destructive: destructive,
      onTap: () => AppRouter.push(context, route),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MerchantSectionTitle(context.tr('Settings & Support')),
        MerchantGroupCard(
          children: [
            const _DarkModeRow(),
            const _LanguageRow(),
            link(
              MerchantIcons.headset,
              const Color(0xFF22A559),
              context.tr('Admin support chat'),
              MainRoutes.riderCustomerServiceChat,
            ),
            link(
              MerchantIcons.shield,
              const Color(0xFFE5484D),
              context.tr('Security & 2FA'),
              MainRoutes.merchantSecurity,
            ),
            link(
              MerchantIcons.helpCircle,
              const Color(0xFF0EA5C6),
              context.tr('FAQs'),
              MainRoutes.merchantFaqs,
            ),
            link(
              MerchantIcons.bell,
              const Color(0xFFF59E0B),
              context.tr('Notifications'),
              MainRoutes.riderNotifications,
            ),
            link(
              MerchantIcons.mapPin,
              const Color(0xFF9B51E0),
              context.tr('Branches & Pickup Points'),
              MainRoutes.merchantBranches,
            ),
            if (!isStaff)
              link(
                MerchantIcons.users,
                const Color(0xFF14B8A6),
                context.tr('Staff Accounts'),
                MainRoutes.merchantStaff,
              ),
            link(
              MerchantIcons.printer,
              const Color(0xFF8E8A94),
              context.tr('Printer Settings'),
              MainRoutes.merchantPrinterSettings,
            ),
            // Required by App Store Guideline 5.1.1(v): accounts created in-app
            // must be deletable in-app.
            link(
              MerchantIcons.trash,
              const Color(0xFFDC2626),
              context.tr('Delete account'),
              MainRoutes.merchantDeleteAccount,
              destructive: true,
            ),
          ],
        ),
        const SizedBox(height: 16),
        MerchantGroupCard(
          children: [
            InkWell(
              onTap: () => showMerchantLogoutDialog(context, ref),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 56),
                child: Center(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MerchantIcon(
                        MerchantIcons.logout,
                        size: 20,
                        color: Color(0xFFDC2626),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        context.tr('Log Out'),
                        style: const TextStyle(
                          fontFamily: 'TT Fors',
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFDC2626),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// Dark mode switch for the merchant app (same setting the rider app uses).
class _DarkModeRow extends ConsumerWidget {
  const _DarkModeRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = ref.watch(themeModeProvider) == ThemeMode.dark;
    return MerchantGroupRow(
      icon: MerchantIcons.moon,
      tileColor: const Color(0xFF5B5BD6),
      title: context.tr('Dark mode'),
      trailing: Switch.adaptive(
        value: isDark,
        activeTrackColor: const Color(0xFF34C759),
        onChanged: (_) => ref.read(themeModeProvider.notifier).toggle(),
      ),
      onTap: () => ref.read(themeModeProvider.notifier).toggle(),
    );
  }
}

/// English / Filipino switch for the merchant app.
class _LanguageRow extends ConsumerWidget {
  const _LanguageRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lang = ref.watch(appLanguageProvider);

    return MerchantGroupRow(
      icon: MerchantIcons.globe,
      tileColor: const Color(0xFF2F7CF6),
      title: context.tr('Language'),
      value: lang == AppLanguage.filipino ? 'Filipino' : 'English',
      showChevron: true,
      onTap: () => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (sheetContext) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final option in const [
                (AppLanguage.english, 'English'),
                (AppLanguage.filipino, 'Filipino'),
              ])
                ListTile(
                  title: Text(
                    option.$2,
                    style: const TextStyle(fontFamily: 'TT Fors'),
                  ),
                  trailing: option.$1 == lang
                      ? MerchantIcon(
                          MerchantIcons.check,
                          size: 22,
                          color: sheetContext.acc(kMerchantProfilePurple),
                        )
                      : null,
                  onTap: () {
                    ref
                        .read(appLanguageProvider.notifier)
                        .setLanguage(option.$1);
                    Navigator.pop(sheetContext);
                  },
                ),
            ],
          ),
        ),
      ),
    );
  }
}
