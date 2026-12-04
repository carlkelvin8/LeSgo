import 'package:lesgo/presentation/provider/main/documents/cod_eligibility_provider.dart';
import 'package:lesgo/presentation/widgets/booking/common/order_design.dart';
import 'package:lesgo/core/utils/money.dart';
import 'package:lesgo/core/utils/voucher_service_utils.dart';
import 'package:lesgo/core/utils/lesbuy_pickup_selection.dart';
import 'package:lesgo/core/theme/app_colors.dart';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import '../../../../../core/constants/routers/booking/booking_routes.dart';
import '../../../../../core/constants/routers/app_router.dart';
import '../../../../../core/utils/responsive_utils.dart';
import '../../../../../core/di/injection.dart';
import '../../../../../core/utils/api_error_mapper.dart';
import '../../../../../core/utils/booking_checkout_payment.dart';
import '../../../../../core/utils/network_guard.dart';
import '../../../../../core/utils/active_order_limit_guard.dart';
import '../../../../../core/utils/lesbuy_manual_delivery_utils.dart';
import '../../../../../data/data_source/order_remote_datasource.dart';
import '../../../../../data/data_source/dto/order/create_order_request_dto.dart';
import '../../../../../data/data_source/dto/address/address_dto.dart';
import '../../../../provider/main/booking/lesbuy/lesbuy_checkout_provider.dart';
import '../../../../provider/main/booking/lesbuy/manual_order_provider.dart';
import '../../../../provider/main/booking/lesbuy/store_detail_provider.dart';
import '../../../../widgets/booking/leseat/checkout/voucher_bottom_sheet.dart';
import '../../../../../core/utils/booking_geo_utils.dart';
import '../../../../provider/main/profile/profile_provider.dart';
import '../../../../provider/main/address/address_provider.dart';
import '../../../../widgets/booking/lesbuy/cart/manual_order_section.dart';
import '../../../../widgets/booking/lesbuy/manual_order/manual_pickup_section.dart';
import '../../../../widgets/booking/lesbuy/cart/store_order_section.dart';
import '../../../../widgets/address/delivery_address_picker.dart';
import '../../../../widgets/booking/common/store_branch_selector.dart';
import '../../../../provider/main/lespay/lespay_provider.dart';
import '../../../../widgets/payment/booking_payment_method_section.dart';
import '../../../../widgets/widgets.dart';

class StoreCartScreen extends ConsumerStatefulWidget {
  const StoreCartScreen({super.key});

  @override
  ConsumerState<StoreCartScreen> createState() => _StoreCartScreenState();
}

class _StoreCartScreenState extends ConsumerState<StoreCartScreen> {
  AddressDto? _selectedAddress;
  String _paymentMethod = 'cash';
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final userId = ref.read(profileProvider).user?.id;
      if (userId != null) {
        await ref.read(addressProvider.notifier).loadAddresses(userId);
      }
      if (!mounted) return;

      final storeState = ref.read(storeDetailProvider);
      final deliveryAddr = ref.read(addressProvider).deliveryAddress;
      await ref
          .read(lesbuyCheckoutProvider.notifier)
          .initialize(storePartnerId: storeState.partnerStoreId);
      _syncDeliveryFeeQuote(ref, deliveryAddr);
    });
  }

  Future<void> _showVoucherPicker(BuildContext context) async {
    final storeState = ref.read(storeDetailProvider);
    final subtotal = storeState.cartTotal;
    final code = await showVoucherBottomSheet(
      context,
      serviceId: BookingServiceIds.lesbuy,
      orderValue: subtotal,
    );
    if (code == null || !mounted) return;

    final error = await ref
        .read(lesbuyCheckoutProvider.notifier)
        .applyVoucher(code, subtotal);
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error ?? 'Voucher applied'),
        backgroundColor: error != null ? Colors.red : Colors.green,
      ),
    );
  }

  void _syncDeliveryFeeQuote(WidgetRef ref, AddressDto? deliveryAddr) {
    final storeState = ref.read(storeDetailProvider);
    final manualState = ref.read(manualOrderProvider);
    final hasStoreItems = storeState.cartItems.isNotEmpty;
    final hasManualItems = manualState.confirmedItems.isNotEmpty;

    if (LesbuyManualDeliveryUtils.isManualOnlyCart(
      hasStoreItems: hasStoreItems,
      hasManualItems: hasManualItems,
    )) {
      ref
          .read(lesbuyCheckoutProvider.notifier)
          .setManualDeliveryFeeUncertain(true);
      return;
    }

    ref
        .read(lesbuyCheckoutProvider.notifier)
        .setManualDeliveryFeeUncertain(false);
    if (deliveryAddr != null) {
      ref
          .read(lesbuyCheckoutProvider.notifier)
          .refreshDeliveryFee(
            dropoffLat: deliveryAddr.latitude,
            dropoffLng: deliveryAddr.longitude,
            hasManualItems: hasManualItems,
            hasStoreItems: hasStoreItems,
          );
    }
  }

  void _showAddressSelector(BuildContext context, WidgetRef ref) {
    showDeliveryAddressPicker(
      context,
      onSelected: (sheetContext, address) {
        setState(() {
          _selectedAddress = address;
        });
        _syncDeliveryFeeQuote(ref, address);
        Navigator.pop(sheetContext);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Delivery address updated'),
            backgroundColor: Colors.green,
            duration: Duration(seconds: 2),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Drop the local selection if that saved address was deleted; the build
    // below then falls back to deliveryAddress or the "add address" prompt.
    ref.listen<List<AddressDto>>(
      addressProvider.select((state) => state.addresses),
      (previous, next) {
        final selected = _selectedAddress;
        if (selected != null && !next.any((a) => a.id == selected.id)) {
          setState(() => _selectedAddress = null);
          _syncDeliveryFeeQuote(ref, ref.read(addressProvider).deliveryAddress);
        }
      },
    );
    ref.listen(manualOrderProvider, (previous, next) {
      if (previous?.confirmedItems.length != next.confirmedItems.length) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _syncDeliveryFeeQuote(
            ref,
            _selectedAddress ?? ref.read(addressProvider).deliveryAddress,
          );
        });
      }
    });

    ref.listen(storeDetailProvider.select((s) => s.cartTotal), (prev, next) {
      if (prev != null && prev != next) {
        ref.read(lesbuyCheckoutProvider.notifier).invalidateVoucher();
      }
    });

    final storeState = ref.watch(storeDetailProvider);
    final storeNotifier = ref.read(storeDetailProvider.notifier);
    final manualOrderState = ref.watch(manualOrderProvider);
    final manualOrderNotifier = ref.read(manualOrderProvider.notifier);
    final profileState = ref.watch(profileProvider);
    final lesbuyCheckout = ref.watch(lesbuyCheckoutProvider);
    final addressState = ref.watch(addressProvider);

    // Get delivery address - use selected address or saved default
    final String userAddress;
    final double dropoffLat;
    final double dropoffLng;
    final String contactName;
    final String? contactPhone;

    if (_selectedAddress != null) {
      userAddress = _selectedAddress!.addressLine1;
      dropoffLat = _selectedAddress!.latitude;
      dropoffLng = _selectedAddress!.longitude;
      contactName = _selectedAddress!.contactName?.isNotEmpty == true
          ? _selectedAddress!.contactName!
          : (profileState.user?.name ?? 'Customer');
      contactPhone = _selectedAddress!.contactPhone?.isNotEmpty == true
          ? _selectedAddress!.contactPhone!
          : profileState.user?.phone;
    } else if (addressState.deliveryAddress != null) {
      final addr = addressState.deliveryAddress!;
      userAddress = addr.addressLine1;
      dropoffLat = addr.latitude;
      dropoffLng = addr.longitude;
      contactName = addr.contactName?.isNotEmpty == true
          ? addr.contactName!
          : (profileState.user?.name ?? 'Customer');
      contactPhone = addr.contactPhone?.isNotEmpty == true
          ? addr.contactPhone!
          : profileState.user?.phone;
    } else {
      userAddress = profileState.address1.isNotEmpty
          ? profileState.address1
          : (profileState.user?.addressLine1 ?? 'No address set');
      dropoffLat = BookingGeoUtils.defaultLat;
      dropoffLng = BookingGeoUtils.defaultLng;
      contactName = profileState.user?.name ?? 'Customer';
      contactPhone = profileState.user?.phone;
    }

    // Calculate totals
    final bool isStoreCartEmpty = storeState.cartItems.isEmpty;
    final bool isManualOrderEmpty = manualOrderState.confirmedItems.isEmpty;
    final bool isCartEmpty = isStoreCartEmpty && isManualOrderEmpty;
    final subtotal = isStoreCartEmpty ? 0.0 : storeState.cartTotal;
    final manualOnly = LesbuyManualDeliveryUtils.isManualOnlyCart(
      hasStoreItems: !isStoreCartEmpty,
      hasManualItems: !isManualOrderEmpty,
    );
    final deliveryFeeUncertain =
        manualOnly || lesbuyCheckout.deliveryFeeUncertain;
    final deliveryFee = deliveryFeeUncertain
        ? 0.0
        : (isCartEmpty ? 0.0 : lesbuyCheckout.deliveryFee);
    final discount = isCartEmpty ? 0.0 : lesbuyCheckout.discount;
    final total = manualOnly
        ? 0.0
        : max(0.0, subtotal + deliveryFee - discount);
    final orderValueUncertain = manualOnly;
    final deliveryNote = manualOnly
        ? LesbuyManualDeliveryUtils.pendingHint
        : (!isManualOrderEmpty && !isStoreCartEmpty)
        ? 'Store delivery is estimated. Manual items may add delivery fee after rider uploads a photo at the shop.'
        : null;
    final orderValueNote = orderValueUncertain
        ? LesbuyManualDeliveryUtils.orderValuePendingHint
        : null;
    final walletMinimum = LesbuyManualDeliveryUtils.walletMinimumAmount(
      orderValueUncertain: orderValueUncertain,
      checkoutTotal: total,
    );

    // Total item count for summary
    final storeItemCount = storeState.cartItems.fold(
      0,
      (sum, item) => sum + item.quantity,
    );
    final manualItemCount = manualOrderState.totalConfirmedItems;
    final totalItemCount = storeItemCount + manualItemCount;

    return Scaffold(
      backgroundColor: OrderDesign.canvas(context),
      body: SafeArea(
        child: Column(
          children: [
            // Header
            const BookingServiceHeader(
              title: 'Checkout',
              orderStyle: true,
              action: SizedBox.shrink(),
            ),

            // Scrollable Content
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    OrderReceiptHeader(
                      title: 'Your shopping bag',
                      detail:
                          '${totalItemCount} ${totalItemCount == 1 ? 'item' : 'items'}',
                      subtotal: !isStoreCartEmpty
                          ? Money.format(subtotal)
                          : null,
                      icon: Icons.shopping_bag_outlined,
                    ),

                    // Delivery Address
                    DeliveryAddressSection(
                      address: userAddress,
                      onTap: () {
                        _showAddressSelector(context, ref);
                      },
                    ),

                    SizedBox(height: ResponsiveUtils.spacing(context, 16)),

                    // Pickup branch (multi-branch stores)
                    if (!isStoreCartEmpty &&
                        lesbuyCheckout.selectedBranch != null) ...[
                      StoreBranchSelector(
                        branches: lesbuyCheckout.branches,
                        selected: lesbuyCheckout.selectedBranch,
                        dropoffLat:
                            ref
                                .watch(addressProvider)
                                .deliveryAddress
                                ?.latitude ??
                            BookingGeoUtils.defaultLat,
                        dropoffLng:
                            ref
                                .watch(addressProvider)
                                .deliveryAddress
                                ?.longitude ??
                            BookingGeoUtils.defaultLng,
                        onSelected: (id) => ref
                            .read(lesbuyCheckoutProvider.notifier)
                            .selectBranch(id),
                      ),
                      SizedBox(height: ResponsiveUtils.spacing(context, 16)),
                    ],

                    // Empty State
                    if (isCartEmpty)
                      Container(
                        width: double.infinity,
                        padding: EdgeInsets.symmetric(
                          vertical: ResponsiveUtils.spacing(context, 48),
                        ),
                        child: Column(
                          children: [
                            Icon(
                              Icons.shopping_cart_outlined,
                              size: 48,
                              color: AppColors.foreground(
                                context,
                                Colors.grey[400]!,
                              ),
                            ),
                            SizedBox(
                              height: ResponsiveUtils.spacing(context, 16),
                            ),
                            Text(
                              'Your cart is empty',
                              style: TextStyle(
                                fontFamily: 'TT Fors',
                                fontSize: ResponsiveUtils.fontSize(context, 16),
                                color: AppColors.foreground(
                                  context,
                                  Colors.grey[600]!,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: Text(
                                'Go to Store',
                                style: TextStyle(
                                  fontFamily: 'TT Fors',
                                  fontSize: ResponsiveUtils.fontSize(
                                    context,
                                    14,
                                  ),
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.accent(
                                    context,
                                    Color(0xFF5F2D82),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Store Order Section
                    if (!isStoreCartEmpty)
                      StoreOrderSection(
                        storeName: storeState.storeName ?? 'Store',
                        items: storeState.cartItems,
                        onQuantityChanged: (index, newQuantity) {
                          final item = storeState.cartItems[index];
                          storeNotifier.updateCartItemQuantity(
                            item.product,
                            newQuantity,
                          );
                        },
                        onRemove: (index) {
                          storeNotifier.removeFromCart(
                            storeState.cartItems[index].product,
                          );
                        },
                        onAddMoreItems: () => Navigator.pop(context),
                      ),

                    // Manual Order Section (below store items)
                    if (!isManualOrderEmpty) ...[
                      SizedBox(height: ResponsiveUtils.spacing(context, 16)),

                      // Pickup Location for manual orders
                      if (isStoreCartEmpty) ...[
                        const ManualPickupSection(),
                        SizedBox(height: ResponsiveUtils.spacing(context, 16)),
                      ],

                      ManualOrderSection(
                        items: manualOrderState.confirmedItems,
                        onIncrement: (itemId) {
                          manualOrderNotifier.incrementConfirmedQuantity(
                            itemId,
                          );
                        },
                        onDecrement: (itemId) {
                          manualOrderNotifier.decrementConfirmedQuantity(
                            itemId,
                          );
                        },
                        onRemove: (itemId) {
                          manualOrderNotifier.removeConfirmedItem(itemId);
                        },
                        onAddMoreItems: () => Navigator.pushNamed(
                          context,
                          BookingRoutes.lesbuyManualOrder,
                          arguments: {'fromCart': true},
                        ),
                      ),
                    ],

                    SizedBox(height: ResponsiveUtils.spacing(context, 16)),

                    // Voucher (scrolls with the page so small screens keep the items visible)
                    VoucherSection(
                      enabled: !isCartEmpty && !orderValueUncertain,
                      appliedVoucher: lesbuyCheckout.voucherCode,
                      onApplyTap: () => _showVoucherPicker(context),
                      onRemoveTap: () {
                        ref
                            .read(lesbuyCheckoutProvider.notifier)
                            .removeVoucher();
                      },
                    ),

                    // Order summary
                    OrderSummarySection(
                      subtotal: subtotal,
                      delivery: deliveryFee,
                      discount: discount,
                      total: total,
                      itemCount: totalItemCount,
                      deliveryFeeUncertain: deliveryFeeUncertain,
                      deliveryFeeNote: deliveryNote,
                      orderValueUncertain: orderValueUncertain,
                      orderValueNote: orderValueNote,
                    ),

                    const SizedBox(height: 16),
                    // Payment Method Section
                    BookingPaymentMethodSection(
                      selectedMethod: _paymentMethod,
                      onMethodChanged: (method) {
                        setState(() => _paymentMethod = method);
                      },
                      enabled: !isCartEmpty,
                      minimumAmount: isCartEmpty ? null : walletMinimum,
                      allowDigitalPayments: !orderValueUncertain,
                    ),

                    SizedBox(height: ResponsiveUtils.spacing(context, 16)),

                    SizedBox(height: ResponsiveUtils.spacing(context, 16)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),

      // Bottom Continue Button
      bottomNavigationBar: Container(
        padding: EdgeInsets.all(ResponsiveUtils.spacing(context, 16)),
        decoration: OrderDesign.dock(context),
        child: SafeArea(
          child: OrderActionWithTotal(
            total:
                !isStoreCartEmpty &&
                    isManualOrderEmpty &&
                    lesbuyCheckout.deliveryFeeKnown &&
                    !deliveryFeeUncertain &&
                    !lesbuyCheckout.isLoadingFare &&
                    !lesbuyCheckout.isValidatingVoucher
                ? total
                : null,
            child: PrimaryButton(
              text: 'Checkout',
              isLoading: _submitting,
              backgroundColor: isCartEmpty
                  ? Theme.of(context).disabledColor
                  : null,
              onPressed: isCartEmpty || _submitting
                  ? null
                  : () async {
                      if (_submitting) return;
                      if (!isStoreCartEmpty && !isManualOrderEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              LesbuyPickupSelection.mixedCartMessage,
                            ),
                          ),
                        );
                        return;
                      }
                      if (!isCartEmpty &&
                          !LesbuyManualDeliveryUtils.hasDeliveryLocation(
                            _selectedAddress ??
                                ref.read(addressProvider).deliveryAddress,
                          )) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              LesbuyManualDeliveryUtils.missingDeliveryMessage,
                            ),
                          ),
                        );
                        return;
                      }
                      if (!isStoreCartEmpty &&
                          !ref.read(lesbuyCheckoutProvider).deliveryFeeKnown) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: const Text(
                              'Could not get the delivery fee. Please retry.',
                            ),
                            action: SnackBarAction(
                              label: 'Retry',
                              onPressed: () => _syncDeliveryFeeQuote(
                                ref,
                                _selectedAddress ??
                                    ref.read(addressProvider).deliveryAddress,
                              ),
                            ),
                          ),
                        );
                        return;
                      }
                      if (isStoreCartEmpty &&
                          isDigitalPaymentMethod(_paymentMethod)) {
                        final cashLocked = ref
                            .read(codEligibilityProvider)
                            .eligibility
                            .isLocked;
                        setState(
                          () => _paymentMethod = cashLocked ? 'wallet' : 'cash',
                        );
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Online payment is not available while the order value is still to be confirmed. '
                              'Switched to ${cashLocked ? 'LesPay' : 'Cash on Delivery'}.',
                            ),
                          ),
                        );
                        return;
                      }
                      if (!await NetworkGuard.ensureOnline(context)) return;
                      if (!await ActiveOrderLimitGuard.ensureCanBook(context)) {
                        return;
                      }

                      // Validate pickup location for manual-only orders
                      final isManualOnly =
                          isStoreCartEmpty && !isManualOrderEmpty;
                      if (isManualOnly && !manualOrderState.hasPickupLocation) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Enter the buying address and tap "Pin pickup location" above.',
                            ),
                            backgroundColor: Colors.orange,
                            duration: Duration(seconds: 3),
                          ),
                        );
                        return;
                      }

                      // Pre-check wallet balance before API call
                      if (_paymentMethod == 'wallet') {
                        final lespayBalance = ref.read(lespayProvider).balance;
                        if (lespayBalance < walletMinimum) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                'Insufficient LesPay balance. '
                                'Your balance: ${Money.format(lespayBalance)}, '
                                'required: ${Money.format(walletMinimum)}. '
                                'Please top up your wallet first.',
                              ),
                              backgroundColor: Colors.red,
                              duration: const Duration(seconds: 4),
                            ),
                          );
                          return;
                        }
                      }

                      // Create LesBuy order using API
                      setState(() => _submitting = true);
                      try {
                        if (!context.mounted) return;
                        if (!await ensurePaymentMethodAllowed(
                          ref,
                          paymentMethod: _paymentMethod,
                          context: context,
                        )) {
                          return;
                        }
                        if (!context.mounted) return;

                        final orderDataSource = getIt<OrderRemoteDataSource>();
                        final dropoffAddress = userAddress;
                        final dropoffContactName = contactName;
                        final dropoffContactPhone = contactPhone;

                        // Prepare order items
                        final orderItems = <OrderItemDto>[];

                        // Add store items
                        for (final item in storeState.cartItems) {
                          orderItems.add(
                            OrderItemDto(
                              name: item.product.name,
                              source: 'store',
                              quantity: item.quantity,
                              estimatedPrice: item.product.price,
                              notes: 'Store item',
                            ),
                          );
                        }

                        // Add manual items
                        for (final item in manualOrderState.confirmedItems) {
                          orderItems.add(
                            OrderItemDto(
                              name: item.name,
                              source: 'manual',
                              quantity: item.quantity,
                              estimatedPrice:
                                  0.0, // Manual items don't have price
                              notes: item.description,
                            ),
                          );
                        }

                        final checkoutQuote = ref.read(lesbuyCheckoutProvider);
                        final isManualOnlyCheckout =
                            isStoreCartEmpty && !isManualOrderEmpty;

                        final createOrderRequest = CreateOrderRequestDto(
                          serviceId: 4,
                          // Store orders name the store and branch so the
                          // server sets the pickup point from that branch.
                          partnerId: isStoreCartEmpty
                              ? null
                              : checkoutQuote.partnerId,
                          partnerBranchId: isStoreCartEmpty
                              ? null
                              : checkoutQuote.selectedBranchId,
                          estimatedDistanceM: isManualOnlyCheckout
                              ? BookingGeoUtils.distanceMeters(
                                  lat1: manualOrderState.pickupLat!,
                                  lng1: manualOrderState.pickupLng!,
                                  lat2: dropoffLat,
                                  lng2: dropoffLng,
                                )
                              : checkoutQuote.estimatedDistanceM,
                          pickup: LesbuyPickupSelection.select(
                            hasStoreItems: !isStoreCartEmpty,
                            hasManualItems: !isManualOrderEmpty,
                            store: OrderAddressDto(
                              address:
                                  checkoutQuote
                                          .selectedBranch
                                          ?.address
                                          .isNotEmpty ==
                                      true
                                  ? checkoutQuote.selectedBranch!.address
                                  : storeState.storeName ?? 'Store',
                              lat: checkoutQuote.pickupLat,
                              lng: checkoutQuote.pickupLng,
                              contactName: storeState.storeName ?? 'Store',
                            ),
                            manual: manualOrderState.hasPickupLocation
                                ? OrderAddressDto(
                                    address:
                                        manualOrderState.pickupLocationName!,
                                    lat: manualOrderState.pickupLat!,
                                    lng: manualOrderState.pickupLng!,
                                  )
                                : null,
                          ),
                          dropoff: OrderAddressDto(
                            address: dropoffAddress,
                            lat: dropoffLat,
                            lng: dropoffLng,
                            contactName: dropoffContactName,
                            contactPhone: dropoffContactPhone,
                          ),
                          notes: 'LesBuy order: ${orderItems.length} items',
                          paymentMethod: _paymentMethod,
                          voucherCode: isManualOnlyCheckout
                              ? null
                              : checkoutQuote.voucherCode,
                          discountAmount: isManualOnlyCheckout ? 0 : discount,
                          items: orderItems,
                          meta: {
                            'store_name': storeState.storeName,
                            'subtotal': subtotal,
                            'delivery_fee': deliveryFee,
                            'delivery_fee_uncertain': isManualOnlyCheckout,
                            'manual_items_delivery_uncertain':
                                !isManualOrderEmpty && !isManualOnlyCheckout,
                            'discount': discount,
                            'voucher_code': checkoutQuote.voucherCode,
                            'total': total,
                            'grand_total': total,
                            'order_type': isManualOnlyCheckout
                                ? 'lesbuy_manual'
                                : 'lesbuy',
                            if (isManualOnlyCheckout) ...{
                              'manual_pickup_source': 'customer_pin',
                              'order_value_uncertain': true,
                              'minimum_order_exempt': true,
                            },
                          },
                        );

                        print('🔵 LesBuy: Creating order with API...');
                        final response = await orderDataSource.createOrder(
                          createOrderRequest,
                        );
                        print(
                          '🟢 LesBuy: Order created successfully - ID: ${response.data.id}',
                        );

                        final payAmount =
                            LesbuyManualDeliveryUtils.resolveCheckoutPayAmount(
                              orderValueUncertain: isManualOnlyCheckout,
                              checkoutTotal: total,
                              apiEffectiveTotal:
                                  response.data.effectiveTotalAmount,
                            );

                        if (!context.mounted) return;

                        final paid = await completeBookingPayment(
                          context: context,
                          ref: ref,
                          orderId: response.data.id,
                          amount: payAmount,
                          paymentMethod: _paymentMethod,
                          serviceLabel: 'LesBuy',
                        );
                        if (!paid) return;

                        await storeNotifier.clearCart();
                        ref.read(manualOrderProvider.notifier).clearAll();

                        if (context.mounted) {
                          final orderId = response.data.id.toString();

                          // Navigate to driver finding screen
                          AppRouter.pushReplacement(
                            context,
                            BookingRoutes.driverFinding,
                            arguments: {
                              'orderId': orderId,
                              'orderType': 'LesBuy',
                              'orderData': {
                                'storeItems': storeState.cartItems
                                    .map(
                                      (item) => {
                                        'productName': item.product.name,
                                        'quantity': item.quantity,
                                        'price': item.product.price,
                                      },
                                    )
                                    .toList(),
                                'manualItems': manualOrderState.confirmedItems
                                    .map(
                                      (item) => {
                                        'name': item.name,
                                        'quantity': item.quantity,
                                        'description': item.description,
                                      },
                                    )
                                    .toList(),
                                'total': total,
                                'subtotal': subtotal,
                                'deliveryFee': deliveryFee,
                                'deliveryFeeUncertain': isManualOnlyCheckout,
                                'orderValueUncertain': isManualOnlyCheckout,
                              },
                            },
                          );
                        }
                      } catch (e) {
                        print('🔴 LesBuy: Error creating order - $e');
                        // Debug: Print full error details
                        if (e is DioException) {
                          print(
                            '🔴 DioException status: ${e.response?.statusCode}',
                          );
                          print('🔴 DioException data: ${e.response?.data}');
                        }
                        if (context.mounted) {
                          final msg = ApiErrorMapper.message(
                            e,
                            fallbackEn:
                                'Could not place your order. Please try again.',
                            fallbackTl:
                                'Hindi mailagay ang order. Subukan muli.',
                          );
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(msg),
                              backgroundColor: Colors.red,
                              duration: const Duration(seconds: 4),
                            ),
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _submitting = false);
                      }
                    },
            ),
          ),
        ),
      ),
    );
  }
}
