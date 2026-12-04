import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/app_localization.dart';
import '../../provider/main/documents/cod_eligibility_provider.dart';
import '../../provider/main/lespay/lespay_provider.dart';
import 'cod_advisory.dart';
import 'payment_method_selector.dart';

/// Payment method picker for booking flows (LesGo, LesRide, LesEat, LesBuy).
class BookingPaymentMethodSection extends ConsumerStatefulWidget {
  const BookingPaymentMethodSection({
    super.key,
    required this.selectedMethod,
    required this.onMethodChanged,
    this.enabled = true,
    this.minimumAmount,
    this.allowDigitalPayments = true,
    this.cashTitle = 'Cash on Delivery',
    this.cashSubtitle = 'Pay with cash when order arrives',
  });

  final String selectedMethod;
  final ValueChanged<String> onMethodChanged;
  final bool enabled;
  final double? minimumAmount;

  /// Hide online payment when the amount to charge is not known yet.
  final bool allowDigitalPayments;
  final String cashTitle;
  final String cashSubtitle;

  @override
  ConsumerState<BookingPaymentMethodSection> createState() =>
      _BookingPaymentMethodSectionState();
}

class _BookingPaymentMethodSectionState
    extends ConsumerState<BookingPaymentMethodSection> {
  bool _followUpScheduled = false;
  bool _checkingCash = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(lespayProvider.notifier).refreshBalance();
      // An admin may have approved the ID since the last booking screen.
      ref.read(codEligibilityProvider.notifier).refresh();
    });
  }

  /// Moves a locked cash selection to LesPay and tells the customer why, once.
  void _scheduleCodFollowUp() {
    if (_followUpScheduled) return;
    _followUpScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _followUpScheduled = false;
      if (!mounted) return;
      final current = ref.read(codEligibilityProvider);
      final cod = current.eligibility;
      if (!cod.isLocked) return;
      if (widget.selectedMethod == 'cash') widget.onMethodChanged('wallet');
      // Wait for the fresh answer before interrupting with a dialog.
      if (!current.isLoading &&
          ref.read(codAdvisorySeenProvider) != cod.status &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        showCodAdvisory(context, ref, cod);
      }
    });
  }

  /// A tap on the disabled cash option re-checks first, in case of approval.
  Future<void> _onLockedCashTap() async {
    if (_checkingCash) return;
    _checkingCash = true;
    try {
      final cod = await ref.read(codEligibilityProvider.notifier).refresh();
      if (!mounted) return;
      if (cod.isLocked) {
        await showCodAdvisory(context, ref, cod);
      } else if (widget.enabled) {
        widget.onMethodChanged('cash');
      }
    } finally {
      _checkingCash = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final lespayState = ref.watch(lespayProvider);
    final cod = ref.watch(codEligibilityProvider).eligibility;
    final filipino = ref.watch(appLanguageProvider) == AppLanguage.filipino;
    if (cod.isLocked) _scheduleCodFollowUp();

    return PaymentMethodSelector(
      selectedMethod: widget.selectedMethod,
      onMethodChanged: widget.onMethodChanged,
      enabled: widget.enabled,
      showWallet: true,
      showDigitalPayments: widget.allowDigitalPayments,
      walletBalance: lespayState.balance,
      walletBalanceVisible: lespayState.balanceVisible,
      minimumWalletAmount: widget.minimumAmount,
      cashTitle: widget.cashTitle,
      cashSubtitle: cod.isLocked
          ? cod.optionSubtitle(filipino: filipino)
          : widget.cashSubtitle,
      cashLocked: cod.isLocked,
      onLockedCashTap: _onLockedCashTap,
      notice: cod.isLocked ? CodAdvisoryNotice(eligibility: cod) : null,
    );
  }
}
