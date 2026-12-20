import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/data/data_source/dto/merchant/partner_dto.dart';
import 'package:lezgo_rider/presentation/provider/auth/rider_auth_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_analytics_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_profile_provider.dart';
import 'package:lezgo_rider/presentation/widgets/common/merchant_icons.dart';
import 'package:lezgo_rider/presentation/widgets/main/merchantside/profile/merchant_business_overview.dart';
import 'package:lezgo_rider/presentation/widgets/main/merchantside/profile/merchant_profile_header.dart';
import 'package:lezgo_rider/presentation/widgets/main/merchantside/profile/merchant_profile_info_section.dart';
import 'package:lezgo_rider/presentation/widgets/main/merchantside/profile/merchant_settings_section.dart';

class _Auth extends RiderAuthNotifier {
  final String role;
  _Auth(this.role) {
    state = RiderAuthState(
      isLoggedIn: true,
      user: RiderUser(
        id: 1,
        name: 'Owner',
        email: 'owner@example.test',
        role: role,
        partnerId: 5,
      ),
    );
  }
}

PartnerDto _partner() => PartnerDto(
  id: 5,
  name: 'Test Kitchen',
  category: 'fast food',
  supportPhone: '0900 000 0000',
  supportEmail: 'kitchen@example.test',
  estimatedDeliveryMinutes: 25,
  isOpen: true,
  rating: 4.5,
  totalReviews: 12,
);

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  String role = 'partner_admin',
  Size size = const Size(393, 852),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        riderAuthProvider.overrideWith((ref) => _Auth(role)),
        merchantProfileProvider.overrideWith((ref) async => _partner()),
        merchantReferralCodeProvider.overrideWith((ref) async => 'ABC123'),
        merchantWeekAnalyticsPreviewProvider.overrideWithValue(
          const AsyncData(
            MerchantAnalyticsSummary(
              totalOrders: 42,
              totalRevenue: 18540,
              cancellationRate: 0,
              averageRating: 4.5,
              totalReviews: 12,
            ),
          ),
        ),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
          ),
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    ),
  );
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('header shows name, category, contacts and edit button', (
    tester,
  ) async {
    await _pump(tester, const MerchantProfileHeader());
    expect(find.text('Test Kitchen'), findsOneWidget);
    expect(find.text('Fast food'), findsOneWidget);
    expect(find.text('0900 000 0000'), findsOneWidget);
    expect(find.text('kitchen@example.test'), findsOneWidget);
    expect(find.byTooltip('Edit Information'), findsOneWidget);
  });

  testWidgets('staff cannot edit the store information', (tester) async {
    await _pump(tester, const MerchantProfileHeader(), role: 'partner_staff');
    expect(find.byTooltip('Edit Information'), findsNothing);
  });

  testWidgets('info section shows store status, prep time, referral code', (
    tester,
  ) async {
    await _pump(tester, const MerchantProfileInfoSection());
    expect(find.text('Store Status'), findsOneWidget);
    expect(find.text('Prep Time'), findsOneWidget);
    expect(find.text('Referral Code'), findsOneWidget);
    expect(find.textContaining('25'), findsWidgets);
    expect(find.text('ABC123'), findsOneWidget);
  });

  testWidgets('business overview shows real week stats', (tester) async {
    await _pump(tester, const MerchantBusinessOverview());
    expect(find.text('Business Overview'), findsOneWidget);
    expect(find.text('This Week'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(find.text('0%'), findsOneWidget);
    expect(find.text('Total Orders'), findsOneWidget);
    expect(find.text('Total Sales'), findsOneWidget);
    expect(find.text('Cancel Rate'), findsOneWidget);
  });

  testWidgets('settings list has all rows and a separate Log Out', (
    tester,
  ) async {
    await _pump(tester, const MerchantSettingsSection());
    for (final t in [
      'Dark mode',
      'Language',
      'Security & 2FA',
      'FAQs',
      'Notifications',
      'Staff Accounts',
      'Printer Settings',
      'Delete account',
      'Log Out',
    ]) {
      expect(find.text(t), findsOneWidget, reason: t);
    }
  });

  testWidgets('staff do not see Staff Accounts', (tester) async {
    await _pump(
      tester,
      const MerchantSettingsSection(),
      role: 'partner_staff',
    );
    expect(find.text('Staff Accounts'), findsNothing);
    expect(find.text('Log Out'), findsOneWidget);
  });

  testWidgets('Log Out asks for confirmation', (tester) async {
    await _pump(tester, const MerchantSettingsSection());
    await tester.tap(find.text('Log Out'));
    await tester.pumpAndSettle();
    expect(find.text('Are you sure you want to logout?'), findsOneWidget);
  });

  testWidgets('uses the premium line icons', (tester) async {
    await _pump(tester, const MerchantSettingsSection());
    expect(
      find.byWidgetPredicate(
        (w) => w is MerchantIcon && w.icon == MerchantIcons.logout,
      ),
      findsWidgets,
    );
  });

  for (final size in const [Size(320, 640), Size(360, 740), Size(393, 852)]) {
    for (final scale in const [1.0, 1.3]) {
      testWidgets('no overflow at $size, text x$scale', (tester) async {
        await _pump(
          tester,
          const Column(
            children: [
              MerchantProfileHeader(),
              MerchantProfileInfoSection(),
              MerchantBusinessOverview(),
              MerchantQuickLinks(),
              MerchantSettingsSection(),
            ],
          ),
          size: size,
          textScale: scale,
        );
        expect(tester.takeException(), isNull);
      });
    }
  }
}
