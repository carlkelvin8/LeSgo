import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/services/merchant_wallet_api.dart';
import '../../../../core/utils/merchant_staff_permissions.dart';
import '../../../../core/utils/merchant_transfer_commission_utils.dart';
import '../../../../data/data_source/merchant_withdrawal_datasource.dart';
import '../../../../data/data_source/dto/merchant/withdrawal_request_dto.dart';
import '../../auth/rider_auth_provider.dart';
import '../../../../core/utils/api_error_mapper.dart';

class MerchantTopUpCheckout {
  final String invoiceId;
  final String invoiceUrl;

  const MerchantTopUpCheckout({
    required this.invoiceId,
    required this.invoiceUrl,
  });
}

class MerchantWalletState {
  final double balance;
  final double availableBalance;
  final double pendingWithdrawals;
  final bool isLoading;
  final bool isTransferring;
  final bool isWithdrawing;
  final String? error;
  final List<Map<String, dynamic>> transactions;
  final WithdrawalSummaryDto? withdrawalSummary;

  const MerchantWalletState({
    this.balance = 0,
    this.availableBalance = 0,
    this.pendingWithdrawals = 0,
    this.isLoading = false,
    this.isTransferring = false,
    this.isWithdrawing = false,
    this.error,
    this.transactions = const [],
    this.withdrawalSummary,
  });

  String get balanceFormatted => 'PHP ${balance.toStringAsFixed(2)}';
  String get availableBalanceFormatted =>
      'PHP ${availableBalance.toStringAsFixed(2)}';
  String get pendingWithdrawalsFormatted =>
      'PHP ${pendingWithdrawals.toStringAsFixed(2)}';

  MerchantWalletState copyWith({
    double? balance,
    double? availableBalance,
    double? pendingWithdrawals,
    bool? isLoading,
    bool? isTransferring,
    bool? isWithdrawing,
    String? error,
    List<Map<String, dynamic>>? transactions,
    WithdrawalSummaryDto? withdrawalSummary,
    bool clearError = false,
  }) {
    return MerchantWalletState(
      balance: balance ?? this.balance,
      availableBalance: availableBalance ?? this.availableBalance,
      pendingWithdrawals: pendingWithdrawals ?? this.pendingWithdrawals,
      isLoading: isLoading ?? this.isLoading,
      isTransferring: isTransferring ?? this.isTransferring,
      isWithdrawing: isWithdrawing ?? this.isWithdrawing,
      error: clearError ? null : (error ?? this.error),
      transactions: transactions ?? this.transactions,
      withdrawalSummary: withdrawalSummary ?? this.withdrawalSummary,
    );
  }
}

class MerchantWalletNotifier extends StateNotifier<MerchantWalletState> {
  MerchantWalletNotifier(this.ref) : super(const MerchantWalletState()) {
    loadWallet();
  }

  final Ref ref;
  final _withdrawalDataSource = MerchantWithdrawalDataSource();
  int _loadRevision = 0;

  bool get canManageWallet {
    final user = ref.read(riderAuthProvider).user;
    if (user == null) return false;
    if (user.isMerchant) return true;
    return MerchantStaffPermissions.userCan(
      isMerchantOwner: false,
      staffRole: user.staffInfo?.role,
      explicitPermissions: user.staffInfo?.permissions,
      permission: MerchantStaffPermissions.manageWallet,
    );
  }

  /// Checkout opened by this session's last top-up, not yet credited.
  MerchantTopUpCheckout? _pendingTopUp;
  DateTime? _pendingTopUpStartedAt;
  bool _confirmingTopUp = false;

  /// How long to keep asking the server about a checkout the merchant left.
  /// After this the server's own reconciliation still credits a late payment.
  static const _pendingTopUpWindow = Duration(minutes: 30);

  Future<void> loadWallet({bool silent = false}) async {
    if (!mounted || !canManageWallet) return;
    final revision = ++_loadRevision;
    if (!silent) {
      state = state.copyWith(isLoading: true, clearError: true);
    }

    // A paid checkout is credited here, before the balance is read, so the
    // merchant sees the money as soon as they come back from PayMongo.
    await confirmPendingTopUp();
    if (!mounted || revision != _loadRevision) return;

    // Balance, history and the withdrawal summary load independently: one
    // failing request must not blank the others.
    final results = await Future.wait<Object?>([
      _capture(MerchantWalletApi.getWallet),
      _capture(MerchantWalletApi.getTransactions),
      _capture(_withdrawalDataSource.getSummary),
    ]);
    if (!mounted || revision != _loadRevision) return;

    final wallet = results[0];
    final transactions = results[1];
    final summary = results[2] is WithdrawalSummaryDto
        ? results[2] as WithdrawalSummaryDto
        : null;
    if (results[2] is _LoadFailure) {
      // Optional: the balance still shows without it.
      debugPrint(
        'Merchant withdrawal summary failed: ${(results[2] as _LoadFailure).error}',
      );
    }

    final walletOk = wallet is Map<String, dynamic>;
    final transactionsOk = transactions is List<Map<String, dynamic>>;
    final balance = walletOk ? _toDouble(wallet['balance']) : state.balance;

    final failure = !walletOk
        ? wallet as _LoadFailure
        : (!transactionsOk ? transactions as _LoadFailure : null);

    state = state.copyWith(
      balance: balance,
      availableBalance: summary?.availableBalance ?? balance,
      pendingWithdrawals: summary?.pendingWithdrawals ?? state.pendingWithdrawals,
      transactions: transactionsOk ? transactions : null,
      withdrawalSummary: summary,
      isLoading: false,
      error: failure == null
          ? null
          : MerchantWalletApi.extractError(failure.error),
      clearError: failure == null,
    );
  }

  static Future<Object?> _capture(Future<Object?> Function() load) async {
    try {
      return await load();
    } catch (e) {
      return _LoadFailure(e);
    }
  }

  /// Creates a PayMongo checkout for [amount] and remembers it so the top-up
  /// is confirmed with the server once the merchant returns to the app.
  Future<MerchantTopUpCheckout> startTopUp(double amount) async {
    final result = await MerchantWalletApi.createTopUpInvoice(amount: amount);
    final invoiceId = (result['invoice_id'] ?? result['id'])?.toString() ?? '';
    final invoiceUrl = (result['invoice_url'] ??
                result['checkout_url'] ??
                result['payment_url'])
            ?.toString() ??
        '';
    if (invoiceId.isEmpty || invoiceUrl.isEmpty) {
      throw StateError('No payment link received. Please try again.');
    }
    final checkout = MerchantTopUpCheckout(
      invoiceId: invoiceId,
      invoiceUrl: invoiceUrl,
    );
    _pendingTopUp = checkout;
    _pendingTopUpStartedAt = DateTime.now();
    return checkout;
  }

  /// Asks the server to verify the open checkout with PayMongo and credit the
  /// wallet. Returns true when the top-up is credited.
  Future<bool> confirmPendingTopUp() async {
    final checkout = _pendingTopUp;
    final startedAt = _pendingTopUpStartedAt;
    if (checkout == null || _confirmingTopUp || !mounted) return false;
    if (startedAt != null &&
        DateTime.now().difference(startedAt) > _pendingTopUpWindow) {
      _clearPendingTopUp();
      return false;
    }

    _confirmingTopUp = true;
    try {
      await MerchantWalletApi.confirmTopUp(invoiceId: checkout.invoiceId);
      _clearPendingTopUp();
      return true;
    } on DioException catch (e) {
      final code = e.response?.statusCode;
      // 402: not paid yet, keep asking on the next refresh.
      // 404/422: the server has no such top-up, stop asking.
      if (code == 404 || code == 422) _clearPendingTopUp();
      return false;
    } catch (_) {
      return false;
    } finally {
      _confirmingTopUp = false;
    }
  }

  void _clearPendingTopUp() {
    _pendingTopUp = null;
    _pendingTopUpStartedAt = null;
  }

  Future<bool> transferToRider({
    required String recipientEmail,
    required double amount,
    String? note,
  }) async {
    if (!mounted) return false;
    if (!canManageWallet) {
      state = state.copyWith(
        error: 'Your staff role cannot send LeSpay payments.',
      );
      return false;
    }
    if (amount <= 0) {
      state = state.copyWith(error: 'Enter a valid amount.');
      return false;
    }
    if (amount > state.balance) {
      state = state.copyWith(error: 'Insufficient LesPay balance.');
      return false;
    }

    state = state.copyWith(isTransferring: true, clearError: true);
    try {
      await MerchantWalletApi.transferToRider(
        recipientEmail: recipientEmail,
        amount: amount,
        note: note,
      );
      await loadWallet(silent: true);
      if (!mounted) return false;
      state = state.copyWith(isTransferring: false);
      return true;
    } catch (e) {
      if (!mounted) return false;
      state = state.copyWith(
        isTransferring: false,
        error: MerchantWalletApi.extractError(e),
      );
      return false;
    }
  }

  /// Request a withdrawal
  Future<WithdrawalRequestDto?> requestWithdrawal({
    required double amount,
    required String payoutMethod,
    required String payoutAccountNumber,
    required String payoutAccountName,
    String? payoutBankName,
  }) async {
    if (!mounted) return null;
    if (!canManageWallet) {
      state = state.copyWith(
        error: 'Your staff role cannot request withdrawals.',
      );
      return null;
    }

    // Validate amount
    final summary = state.withdrawalSummary;
    if (summary != null) {
      if (amount < summary.minWithdrawalAmount) {
        state = state.copyWith(
          error:
              'Minimum withdrawal amount is PHP ${summary.minWithdrawalAmount.toStringAsFixed(2)}.',
        );
        return null;
      }
      if (amount > summary.maxWithdrawalAmount) {
        state = state.copyWith(
          error:
              'Maximum withdrawal amount is PHP ${summary.maxWithdrawalAmount.toStringAsFixed(2)}.',
        );
        return null;
      }
    }

    if (amount <= 0) {
      state = state.copyWith(error: 'Enter a valid amount.');
      return null;
    }

    if (amount > state.availableBalance) {
      state = state.copyWith(
        error:
            'Insufficient available balance. You have PHP ${state.availableBalance.toStringAsFixed(2)} available.',
      );
      return null;
    }

    state = state.copyWith(isWithdrawing: true, clearError: true);
    try {
      final withdrawal = await _withdrawalDataSource.createWithdrawal(
        amount: amount,
        payoutMethod: payoutMethod,
        payoutAccountNumber: payoutAccountNumber,
        payoutAccountName: payoutAccountName,
        payoutBankName: payoutBankName,
      );

      // Reload wallet to update balances
      await loadWallet(silent: true);

      if (!mounted) return withdrawal;
      state = state.copyWith(isWithdrawing: false);
      return withdrawal;
    } catch (e) {
      if (!mounted) return null;
      state = state.copyWith(
        isWithdrawing: false,
        error: ApiErrorMapper.message(e),
      );
      return null;
    }
  }

  String transferPreview(double amount) {
    return MerchantTransferCommissionUtils.breakdownLabel(amount);
  }

  static double _toDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value) ?? 0;
    return 0;
  }
}

class _LoadFailure {
  const _LoadFailure(this.error);
  final Object error;
}

final merchantWalletProvider =
    StateNotifierProvider<MerchantWalletNotifier, MerchantWalletState>((ref) {
  // One wallet per signed-in account: switching accounts must not show the
  // previous store's balance, and a wallet created before the user finished
  // loading must load once they have.
  ref.watch(riderAuthProvider.select((s) => s.user?.id));
  return MerchantWalletNotifier(ref);
});
