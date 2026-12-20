import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/di/injection.dart';
import '../../../../../core/utils/api_error_mapper.dart';
import '../../../../../core/utils/booking_geo_utils.dart';
import '../../../../../core/utils/lesbuy_dropoff.dart';
import '../../../../../core/utils/money.dart';
import '../../../../../data/data_source/dto/order/create_order_request_dto.dart';
import '../../../../../data/data_source/dto/voucher/validate_voucher_request_dto.dart';
import '../../../../../data/data_source/dto/partner/store_branch.dart';
import '../../../../../data/data_source/order_remote_datasource.dart';
import '../../../../../data/data_source/partner_remote_datasource.dart';
import '../../../../../data/data_source/voucher_remote_datasource.dart';
import '../../address/address_provider.dart';

class LesbuyCheckoutState {
  final double deliveryFee;
  final double discount;
  final String? voucherCode;
  final String? voucherError;
  final bool isLoadingFare;
  final bool isValidatingVoucher;
  final double pickupLat;
  final double pickupLng;
  final int? partnerId;
  final int estimatedDistanceM;
  final bool deliveryFeeUncertain;

  /// Open branches of the store, nearest to the delivery address first.
  final List<StoreBranch> branches;
  final int? selectedBranchId;

  StoreBranch? get selectedBranch {
    for (final b in branches) {
      if (b.id == selectedBranchId) return b;
    }
    return null;
  }

  /// True only once a real fare estimate has been received for the current
  /// drop-off. Store checkouts must not proceed while this is false.
  final bool deliveryFeeKnown;
  final ({double lat, double lng})? quotedDropoff;

  /// The item subtotal [deliveryFee] was quoted for: the API's service fee
  /// grows with it.
  final double? quotedOrderValue;

  bool hasQuoteFor(OrderAddressDto? dropoff, {required double orderValue}) =>
      deliveryFeeKnown &&
      !isLoadingFare &&
      dropoff != null &&
      quotedDropoff == (lat: dropoff.lat, lng: dropoff.lng) &&
      quotedOrderValue == Money.toCentavos(orderValue);

  const LesbuyCheckoutState({
    this.deliveryFee = 0,
    this.discount = 0,
    this.voucherCode,
    this.voucherError,
    this.isLoadingFare = false,
    this.isValidatingVoucher = false,
    this.pickupLat = BookingGeoUtils.defaultLat,
    this.pickupLng = BookingGeoUtils.defaultLng,
    this.partnerId,
    this.estimatedDistanceM = 5000,
    this.deliveryFeeUncertain = false,
    this.branches = const [],
    this.selectedBranchId,
    this.deliveryFeeKnown = false,
    this.quotedDropoff,
    this.quotedOrderValue,
  });

  LesbuyCheckoutState copyWith({
    double? deliveryFee,
    double? discount,
    String? voucherCode,
    String? voucherError,
    bool? isLoadingFare,
    bool? isValidatingVoucher,
    double? pickupLat,
    double? pickupLng,
    int? partnerId,
    int? estimatedDistanceM,
    bool? deliveryFeeUncertain,
    bool? deliveryFeeKnown,
    bool clearVoucher = false,
    bool clearVoucherError = false,
    List<StoreBranch>? branches,
    int? selectedBranchId,
    ({double lat, double lng})? quotedDropoff,
    double? quotedOrderValue,
  }) {
    return LesbuyCheckoutState(
      deliveryFee: deliveryFee ?? this.deliveryFee,
      discount: discount ?? this.discount,
      voucherCode: clearVoucher ? null : (voucherCode ?? this.voucherCode),
      voucherError: clearVoucherError
          ? null
          : (voucherError ?? this.voucherError),
      isLoadingFare: isLoadingFare ?? this.isLoadingFare,
      isValidatingVoucher: isValidatingVoucher ?? this.isValidatingVoucher,
      pickupLat: pickupLat ?? this.pickupLat,
      pickupLng: pickupLng ?? this.pickupLng,
      partnerId: partnerId ?? this.partnerId,
      estimatedDistanceM: estimatedDistanceM ?? this.estimatedDistanceM,
      deliveryFeeUncertain: deliveryFeeUncertain ?? this.deliveryFeeUncertain,
      branches: branches ?? this.branches,
      selectedBranchId: selectedBranchId ?? this.selectedBranchId,
      deliveryFeeKnown: deliveryFeeKnown ?? this.deliveryFeeKnown,
      quotedDropoff: quotedDropoff ?? this.quotedDropoff,
      quotedOrderValue: quotedOrderValue ?? this.quotedOrderValue,
    );
  }
}

class LesbuyCheckoutNotifier extends StateNotifier<LesbuyCheckoutState> {
  LesbuyCheckoutNotifier(this._ref) : super(const LesbuyCheckoutState());

  final Ref _ref;
  final OrderRemoteDataSource _orders = getIt<OrderRemoteDataSource>();
  final VoucherRemoteDataSource _vouchers = getIt<VoucherRemoteDataSource>();
  final PartnerRemoteDataSource _partners = getIt<PartnerRemoteDataSource>();
  int _fareRequest = 0;
  bool _initializing = false;

  Future<void> initialize({required String? storePartnerId}) async {
    final id = int.tryParse(storePartnerId ?? '');
    _fareRequest++;
    state = LesbuyCheckoutState(partnerId: id);
    _initializing = true;
    try {
      if (id != null) await _loadPartnerPickup(id);
    } finally {
      _initializing = false;
    }
  }

  Future<void> _loadPartnerPickup(int partnerId) async {
    // Multi-branch stores: default to the open branch nearest the customer.
    try {
      final all = await _partners.getBranches(partnerId);
      if (!mounted || state.partnerId != partnerId) return;
      if (all.isNotEmpty) {
        final drop = _ref.read(addressProvider).deliveryAddress;
        final orderable = StoreBranch.orderableNearest(
          all,
          drop?.latitude ?? BookingGeoUtils.defaultLat,
          drop?.longitude ?? BookingGeoUtils.defaultLng,
        );
        if (orderable.isNotEmpty) {
          final branch = orderable.first;
          state = state.copyWith(
            branches: orderable,
            selectedBranchId: branch.id,
            pickupLat: branch.latitude!,
            pickupLng: branch.longitude!,
          );
          return;
        }
      }
    } catch (_) {
      // Fall back to the store location below.
    }
    try {
      final partner = await _partners.getPartner(partnerId);
      if (!mounted || state.partnerId != partnerId) return;
      // Use partner's actual coordinates (from primary branch) as pickup point
      if (partner.latitude != null && partner.longitude != null) {
        state = state.copyWith(
          pickupLat: partner.latitude!,
          pickupLng: partner.longitude!,
        );
      }
    } catch (_) {}
  }

  /// Switch the pickup branch and re-price delivery from it.
  Future<void> selectBranch(
    int branchId, {
    required OrderAddressDto? dropoff,
    required double orderValue,
  }) async {
    final match = state.branches.where((b) => b.id == branchId);
    if (match.isEmpty || branchId == state.selectedBranchId) return;
    final branch = match.first;
    state = state.copyWith(
      selectedBranchId: branch.id,
      pickupLat: branch.latitude!,
      pickupLng: branch.longitude!,
    );
    invalidateVoucher();
    await refreshDeliveryFee(dropoff: dropoff, orderValue: orderValue);
  }

  void setManualDeliveryFeeUncertain(bool uncertain) {
    if (uncertain) {
      _fareRequest++;
      state = state.copyWith(
        deliveryFeeUncertain: true,
        deliveryFee: 0,
        estimatedDistanceM: 0,
        isLoadingFare: false,
        deliveryFeeKnown: false,
      );
      return;
    }
    state = state.copyWith(deliveryFeeUncertain: false);
  }

  Future<void> refreshDeliveryFee({
    required OrderAddressDto? dropoff,
    required double orderValue,
  }) async {
    if (_initializing) return;
    final request = ++_fareRequest;
    if (dropoff == null || !LesbuyDropoff.isValid(dropoff)) {
      invalidateVoucher();
      _markFeeUnavailable();
      return;
    }
    final location = (lat: dropoff.lat, lng: dropoff.lng);
    final value = Money.toCentavos(orderValue);
    if (state.quotedDropoff != location) invalidateVoucher();

    final rawDistanceM = BookingGeoUtils.distanceMeters(
      lat1: state.pickupLat,
      lng1: state.pickupLng,
      lat2: dropoff.lat,
      lng2: dropoff.lng,
    );

    // Clamp distance to a reasonable delivery radius (500m – 25km)
    final distanceM = rawDistanceM.clamp(500, 25000);

    state = state.copyWith(
      isLoadingFare: true,
      deliveryFeeKnown: false,
      estimatedDistanceM: distanceM,
      quotedDropoff: location,
      quotedOrderValue: value,
    );

    try {
      final fee = await _orders.getFareEstimateRaw(
        serviceId: 4,
        estimatedDistanceM: distanceM,
        pickupLat: state.pickupLat,
        pickupLng: state.pickupLng,
        dropoffLat: dropoff.lat,
        dropoffLng: dropoff.lng,
        orderValue: value,
      );
      if (!mounted || request != _fareRequest) return;
      final normalizedFee = _normalizeDeliveryFee(fee);
      if (normalizedFee == null) {
        _markFeeUnavailable();
        return;
      }
      final feeChanged = normalizedFee != state.deliveryFee;
      state = state.copyWith(
        deliveryFee: normalizedFee,
        isLoadingFare: false,
        deliveryFeeUncertain: false,
        deliveryFeeKnown: true,
      );
      if (feeChanged && state.voucherCode != null) {
        invalidateVoucher();
      }
    } catch (_) {
      if (mounted && request == _fareRequest) _markFeeUnavailable();
    }
  }

  /// Never show an invented price: flag the fee as unknown so the UI can block
  /// checkout and offer a retry.
  void _markFeeUnavailable() {
    state = state.copyWith(
      deliveryFee: 0,
      isLoadingFare: false,
      deliveryFeeUncertain: true,
      deliveryFeeKnown: false,
    );
  }

  /// Drops an applied voucher whose discount was computed for an order total
  /// that has since changed (cart or delivery fee).
  void invalidateVoucher() {
    if (state.voucherCode == null && state.discount == 0) return;
    state = state.copyWith(
      clearVoucher: true,
      discount: 0,
      voucherError:
          'Your order total changed, so the voucher was removed. Apply it again.',
    );
  }

  Future<String?> applyVoucher(String code, double orderSubtotal) async {
    final trimmed = code.trim();
    if (trimmed.isEmpty) return 'Enter a voucher code';
    if (!state.deliveryFeeKnown) return 'Wait for the delivery estimate first.';
    final request = _fareRequest;

    state = state.copyWith(isValidatingVoucher: true, clearVoucherError: true);

    try {
      final response = await _vouchers.validateVoucher(
        ValidateVoucherRequestDto(
          voucherCode: trimmed,
          orderValue: orderSubtotal + state.deliveryFee,
          serviceId: 4,
        ),
      );
      if (!mounted) return null;
      if (request != _fareRequest) {
        state = state.copyWith(isValidatingVoucher: false);
        return 'The delivery estimate changed. Apply the voucher again.';
      }

      final data = response.data;
      if (!data.valid) {
        final msg = data.error ?? response.message;
        state = state.copyWith(
          isValidatingVoucher: false,
          voucherError: msg,
          clearVoucher: true,
          discount: 0,
        );
        return msg;
      }

      final discount = data.discountAmount ?? 0;
      state = state.copyWith(
        isValidatingVoucher: false,
        voucherCode: trimmed.toUpperCase(),
        discount: discount,
        clearVoucherError: true,
      );
      return null;
    } catch (e) {
      if (!mounted) return null;
      final msg = ApiErrorMapper.message(
        e,
        fallbackEn: 'Could not validate the voucher. Please try again.',
        fallbackTl: 'Hindi ma-validate ang voucher. Subukan muli.',
      );
      state = state.copyWith(isValidatingVoucher: false, voucherError: msg);
      return msg;
    }
  }

  void removeVoucher() {
    state = state.copyWith(
      clearVoucher: true,
      discount: 0,
      clearVoucherError: true,
    );
  }

  /// Rejects unreasonable fees (wrong coordinates, extreme distance) as unknown.
  double? _normalizeDeliveryFee(double? fee) {
    if (fee == null) return null;
    if (fee.isNaN || fee.isInfinite || fee < 0 || fee > 500) {
      return null;
    }
    return fee;
  }
}

final lesbuyCheckoutProvider =
    StateNotifierProvider<LesbuyCheckoutNotifier, LesbuyCheckoutState>((ref) {
      return LesbuyCheckoutNotifier(ref);
    });
