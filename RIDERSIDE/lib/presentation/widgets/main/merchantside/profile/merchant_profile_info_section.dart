import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../../../core/services/api_service.dart';
import '../../../../../../core/utils/responsive_utils.dart';
import '../../../../provider/main/merchantside/merchant_profile_provider.dart';
import '../../../../provider/auth/rider_auth_provider.dart';
import '../../../../screens/main/merchantside/merchant_edit_information_screen.dart';
import '../../../../../core/utils/dark_aware_colors.dart';
import '../../../../../core/utils/app_localization.dart';
import '../../../common/merchant_icons.dart';
import 'ios/merchant_ios_widgets.dart';

/// Store controls and details as one grouped card: open/closed switch, prep
/// time, opening hours and referral code.
class MerchantProfileInfoSection extends ConsumerWidget {
  const MerchantProfileInfoSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profileAsync = ref.watch(merchantProfileProvider);
    final isStaff = ref.watch(riderAuthProvider).user?.isStaff == true;
    final referralAsync = ref.watch(merchantReferralCodeProvider);

    return profileAsync.when(
      loading: () => const SizedBox.shrink(),
      error: (_, _) => const SizedBox.shrink(),
      data: (profile) {
        if (profile == null) return const SizedBox.shrink();

        final prepTime = profile.estimatedDeliveryMinutes;
        final hours = profile.openingHours;
        final referral = referralAsync.when(
          loading: () => '…',
          error: (_, _) => context.tr('Not set'),
          data: (code) => code.isNotEmpty ? code : context.tr('Not set'),
        );

        return MerchantGroupCard(
          children: [
            if (!isStaff)
              _StoreStatusRow(initialIsOpen: profile.isOpen ?? false),
            if (prepTime != null && prepTime > 0)
              MerchantGroupRow(
                icon: MerchantIcons.clock,
                tileColor: const Color(0xFFF59E0B),
                title: context.tr('Prep Time'),
                value: '~$prepTime min',
                showChevron: !isStaff,
                onTap: isStaff
                    ? null
                    : () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const MerchantEditInformationScreen(),
                        ),
                      ),
              ),
            if (hours != null && hours.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
                child: _OperatingHoursSummary(hours: hours),
              ),
            MerchantGroupRow(
              icon: MerchantIcons.gift,
              tileColor: const Color(0xFFC320D6),
              title: context.tr('Referral Code'),
              value: referral,
              valueColor: const Color(0xFFC320D6),
            ),
          ],
        );
      },
    );
  }
}

/// Open/Closed switch row. Optimistic: flips at once, rolls back on failure.
class _StoreStatusRow extends ConsumerStatefulWidget {
  const _StoreStatusRow({required this.initialIsOpen});

  final bool initialIsOpen;

  @override
  ConsumerState<_StoreStatusRow> createState() => _StoreStatusRowState();
}

class _StoreStatusRowState extends ConsumerState<_StoreStatusRow> {
  late bool _isOpen;
  bool _isUpdating = false;

  @override
  void initState() {
    super.initState();
    _isOpen = widget.initialIsOpen;
  }

  @override
  void didUpdateWidget(covariant _StoreStatusRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isUpdating && oldWidget.initialIsOpen != widget.initialIsOpen) {
      _isOpen = widget.initialIsOpen;
    }
  }

  Future<void> _onChanged(bool value) async {
    if (_isUpdating) return;

    final previous = _isOpen;
    setState(() {
      _isOpen = value;
      _isUpdating = true;
    });

    try {
      final authState = ref.read(riderAuthProvider);
      final profile = ref.read(merchantProfileProvider).value;
      final partnerId = authState.user?.partnerId ?? profile?.id;

      if (partnerId == null) {
        throw Exception('Partner ID not found. Please login again.');
      }

      final dataSource = ref.read(merchantDataSourceProvider);
      final updated = await dataSource.toggleStoreStatus(partnerId, value);

      if (!mounted) return;

      setState(() {
        _isOpen = updated.isOpen ?? value;
        _isUpdating = false;
      });
      ref.invalidate(merchantProfileProvider);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Store is now ${_isOpen ? "OPEN" : "CLOSED"}'),
          backgroundColor: _isOpen ? Colors.green : Colors.red,
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isOpen = previous;
        _isUpdating = false;
      });
      ref.invalidate(merchantProfileProvider);

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(ApiService.extractError(e)),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return MerchantGroupRow(
      icon: MerchantIcons.store,
      tileColor: const Color(0xFF22A559),
      title: context.tr('Store Status'),
      value: context.tr(_isOpen ? 'Open' : 'Closed'),
      valueColor: _isOpen ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
      trailing: Switch.adaptive(
        value: _isOpen,
        onChanged: _isUpdating ? null : _onChanged,
        activeTrackColor: const Color(0xFF34C759),
      ),
    );
  }
}

class _OperatingHoursSummary extends StatelessWidget {
  final Map<String, dynamic> hours;

  const _OperatingHoursSummary({required this.hours});

  static const _dayOrder = [
    'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday',
  ];

  static const _dayLabels = {
    'monday': 'Mon',
    'tuesday': 'Tue',
    'wednesday': 'Wed',
    'thursday': 'Thu',
    'friday': 'Fri',
    'saturday': 'Sat',
    'sunday': 'Sun',
  };

  @override
  Widget build(BuildContext context) {
    final items = <Widget>[];
    for (final day in _dayOrder) {
      final data = hours[day];
      if (data == null) continue;

      final isClosed = data['closed'] as bool? ?? false;
      final open = data['open'] as String? ?? '--:--';
      final close = data['close'] as String? ?? '--:--';

      items.add(
        Padding(
          padding: EdgeInsets.only(bottom: ResponsiveUtils.spacing(context, 4)),
          child: Row(
            children: [
              SizedBox(
                width: 36,
                child: Text(
                  _dayLabels[day]!,
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: ResponsiveUtils.fontSize(context, 12),
                    fontWeight: FontWeight.w600,
                    color: context.sub(Colors.grey.shade600),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  isClosed ? 'Closed' : '$open — $close',
                  style: TextStyle(
                    fontFamily: 'TT Fors',
                    fontSize: ResponsiveUtils.fontSize(context, 12),
                    fontWeight: FontWeight.w500,
                    color: isClosed ? Colors.red.shade400 : context.txt(Colors.black87),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: EdgeInsets.only(bottom: ResponsiveUtils.spacing(context, 8)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr('Operating Hours:'),
            style: TextStyle(
              fontFamily: 'TT Fors',
              fontSize: ResponsiveUtils.fontSize(context, 14),
              color: context.sub(Colors.grey.shade600),
            ),
          ),
          SizedBox(height: ResponsiveUtils.spacing(context, 4)),
          ...items,
        ],
      ),
    );
  }
}
