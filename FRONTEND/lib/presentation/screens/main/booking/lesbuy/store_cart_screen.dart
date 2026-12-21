import 'package:lesgo/presentation/provider/main/documents/cod_eligibility_provider.dart';
import 'package:lesgo/presentation/widgets/booking/common/order_design.dart';
import 'package:lesgo/core/utils/money.dart';
import 'package:lesgo/core/utils/voucher_service_utils.dart';
import 'package:lesgo/core/utils/lesbuy_pickup_selection.dart';
import 'package:lesgo/core/utils/lesbuy_dropoff.dart';
import 'package:lesgo/core/theme/app_colors.dart';
import 'dart:async';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dio/dio.dart';
import '../../../../../core/constants/routers/booking/booking_routes.dart';
import '../../../../../core/constants/routers/app_router.dart';
import '../../../../../core/utils/responsive_utils.dart';
import '../../../../../core/utils/snackbar_utils.dart';
import '../../../../../core/di/injection.dart';
import '../../../../../core/utils/api_error_mapper.dart';
import '../../../../../core/utils/booking_checkout_payment.dart';
import '../../../../../core/utils/network_guard.dart';
import '../../../../../core/utils/active_order_limit_guard.dart';
import '../../../../../core/utils/lesbuy_manual_delivery_utils.dart';
import '../../../../../data/data_source/order_remote_datasource.dart';
import '../../../../../data/data_source/dto/order/create_order_request_dto.dart';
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
import '../../../../widgets/booking/lesbuy/lesbuy_dropoff_section.dart';
import '../../../../widgets/booking/common/store_branch_selector.dart';
import '../../../../provider/main/lespay/lespay_provider.dart';
import '../../../../widgets/payment/booking_payment_method_section.dart';
import '../../../../widgets/widgets.dart';

class StoreCartScreen extends ConsumerStatefulWidget {
  const StoreCartScreen({super.key, this.initialDropoff});

  final LesbuyDropoff? initialDropoff;

  @override
  ConsumerState<StoreCartScreen> createState() => _StoreCartScreenState();
}

class _StoreCartScreenState extends ConsumerState<StoreCartScreen> {
  late LesbuyDropoff? _dropoffSelection = widget.initialDropoff;
  bool _cartReady = false;
  String _paymentMethod = 'cash';
  bool _submitting = false;

  /// Waits for quick quantity taps to settle before asking for a new fee.
  Timer? _requoteTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final userId = ref.read(profileProvider).user?.id;
      if (userId != null) {
        await ref.read(addressProvider.notifier).loadAddresses(userId);
      }
      if (!mounted) return;

      final storeState = ref.read(storeDetailProvider);
      await ref
          .read(lesbuyCheckoutProvider.notifier)
          .initialize(storePartnerId: storeState.partnerStoreId);
      if (!mounted) return;
      _cartReady = true;
      _syncDeliveryFeeQuote();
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
    if (code == null || !context.mounted) return;

    final error = await ref
        .read(lesbuyCheckoutProvider.notifier)
        .applyVoucher(code, subtotal);
    if (!context.mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(error ?? 'Voucher applied'),
        backgroundColor: error != null ? Colors.red : Colors.green,
      ),
    );
  }

  @override
  void dispose() {
    _requoteTimer?.cancel();
    super.dispose();
  }

  OrderAddressDto? _dropoff(AddressState state) => LesbuyDropoff.resolve(
    selection: _dropoffSelection,
    addresses: state.addresses,
    fallback: state.deliveryAddress,
  );

  void _syncDeliveryFeeQuote() {
    if (!_cartReady) return;
    _requoteTimer?.cancel();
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
        .refreshDeliveryFee(
          dropoff: _dropoff(ref.read(addressProvider)),
          orderValue: storeState.cartTotal,
        );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(addressProvider, (previous, next) {
      final before = previous == null ? null : _dropoff(previous);
      final after = _dropoff(next);
      if (before?.lat != after?.lat || before?.lng != after?.lng) {
        _syncDeliveryFeeQuote();
      }
    });
    ref.listen(manualOrderProvider, (previous, next) {
      if (previous?.confirmedItems.length != next.confirmedItems.length) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _syncDeliveryFeeQuote();
        });
      }
    });

    ref.listen(storeDetailProvider.select((s) => s.cartTotal), (prev, next) {
      if (prev != null && prev != next) {
        ref.read(lesbuyCheckoutProvider.notifier).invalidateVoucher();
        _requoteTimer?.cancel();
        if (next > 0) {
          _requoteTimer = Timer(
            const Duration(milliseconds: 600),
            _syncDeliveryFeeQuote,
          );
        }
      }
    });

    final storeState = ref.watch(storeDetailProvider);
    final storeNotifier = ref.read(storeDetailProvider.notifier);
    final manualOrderState = ref.watch(manualOrderProvider);
    final manualOrderNotifier = ref.read(manualOrderProvider.notifier);
    final profileState = ref.watch(profileProvider);
    final lesbuyCheckout = ref.watch(lesbuyCheckoutProvider);
    final addressState = ref.watch(addressProvider);

    final dropoff = _dropoff(addressState);
    final hasQuote = lesbuyCheckout.hasQuoteFor(
      dropoff,
      orderValue: storeState.cartTotal,
    );

    // Calculate totals
    final bool isStoreCartEmpty = storeState.cartItems.isEmpty;
    final bool isManualOrderEmpty = manualOrderState.confirmedItems.isEmpty;
    final bool isCartEmpty = isStoreCartEmpty && isManualOrderEmpty;
    final subtotal = isStoreCartEmpty ? 0.0 : storeState.cartTotal;
    final manualOnly = LesbuyManualDeliveryUtils.isManualOnlyCart(
      hasStoreItems: !isStoreCartEmpty,
      hasManualItems: !isManualOrderEmpty,
    );
    final deliveryFeeUncertain = manualOnly || !hasQuote;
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
                    LesbuyDropoffSection(
                      dropoff: dropoff,
                      selection: _dropoffSelection,
                      enabled: !_submitting,
                      onSelected: (selection) {
                        if (_submitting) return;
                        setState(() => _dropoffSelection = selection);
                        _syncDeliveryFeeQuote();
                      },
                    ),

                    SizedBox(height: ResponsiveUtils.spacing(context, 16)),

                    // Pickup branch (multi-branch stores)
                    if (!isStoreCartEmpty &&
                        lesbuyCheckout.selectedBranch != null) ...[
                      StoreBranchSelector(
                        branches: lesbuyCheckout.branches,
                        selected: lesbuyCheckout.selectedBranch,
                        dropoffLat: dropoff?.lat ?? BookingGeoUtils.defaultLat,
                        dropoffLng: dropoff?.lng ?? BookingGeoUtils.defaultLng,
                        onSelected: (id) {
                          if (_submitting) return;
                          ref
                              .read(lesbuyCheckoutProvider.notifier)
                              .selectBranch(
                                id,
                                dropoff: dropoff,
                                orderValue: storeState.cartTotal,
                              );
                        },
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
                        onAddMoreItems: () async {
                          // Untyped: the router builds Route<dynamic>, and
                          // stable Flutter rejects it for a typed pushNamed.
                          final selection = await Navigator.pushNamed(
                            context,
                            BookingRoutes.lesbuyManualOrder,
                            arguments: {
                              'fromCart': true,
                              'dropoff': _dropoffSelection,
                            },
                          );
                          if (!context.mounted || selection is! LesbuyDropoff) {
                            return;
                          }
                          setState(() => _dropoffSelection = selection);
                          _syncDeliveryFeeQuote();
                        },
                      ),
                    ],

                    SizedBox(height: ResponsiveUtils.spacing(context, 16)),

                    // Voucher (scrolls with the page so small screens keep the items visible)
                    VoucherSection(
                      enabled: !isCartEmpty && !orderValueUncertain && hasQuote,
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
                      if (dropoff == null) {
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
                          !ref
                              .read(lesbuyCheckoutProvider)
                              .hasQuoteFor(
                                dropoff,
                                orderValue: storeState.cartTotal,
                              )) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: const Text(
                              'Could not get the delivery fee. Please retry.',
                            ),
                            action: SnackBarAction(
                              label: 'Retry',
                              onPressed: _syncDeliveryFeeQuote,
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
                      if (!context.mounted) return;
                      if (!await ActiveOrderLimitGuard.ensureCanBook(context)) {
                        return;
                      }
                      if (!context.mounted || _submitting) return;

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
                        final activeDropoff = _dropoff(
                          ref.read(addressProvider),
                        );
                        if (activeDropoff == null ||
                            activeDropoff.lat != dropoff.lat ||
                            activeDropoff.lng != dropoff.lng ||
                            activeDropoff.address != dropoff.address ||
                            activeDropoff.contactName != dropoff.contactName ||
                            activeDropoff.contactPhone !=
                                dropoff.contactPhone ||
                            (!isStoreCartEmpty &&
                                !identical(
                                  lesbuyCheckout,
                                  ref.read(lesbuyCheckoutProvider),
                                ))) {
                          SnackBarUtils.showWarning(
                            context,
                            'Your delivery details changed. Review checkout and try again.',
                          );
                          return;
                        }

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
                                  lat2: dropoff.lat,
                                  lng2: dropoff.lng,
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
                          dropoff: LesbuyDropoff.forOrder(
                            dropoff,
                            name: profileState.user?.name ?? 'Customer',
                            phone: profileState.user?.phone,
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
                        _dropoffSelection = null;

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
