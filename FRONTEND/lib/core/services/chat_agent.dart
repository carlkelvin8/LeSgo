import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:intl/intl.dart';

import '../../data/data_source/dto/order/order_dto.dart';
import '../../data/data_source/order_remote_datasource.dart';
import '../../data/data_source/dto/support/support_dto.dart';
import '../../data/data_source/support_remote_datasource.dart';
import '../../data/data_source/wallet_remote_datasource.dart';
import '../../domain/entities/support/ibow_expression.dart';
import '../constants/routers/booking/booking_routes.dart';
import '../constants/routers/main/main_routes.dart';
import '../di/injection.dart';
import '../utils/api_error_mapper.dart';
import '../utils/driver_display_utils.dart';
import '../utils/money.dart';
import '../utils/order_cancel_utils.dart';
import '../utils/order_progress.dart';
import '../utils/order_service_labels.dart';
import 'lesly/lesly_booking_bus.dart';
import 'lesly/lesly_language.dart';
import 'lesly/lesly_wake_word.dart';

enum AgentActionKind { cancelOrder, reorder, bookNow, report }

/// Something Lesly can do for the customer, but only after they confirm it
/// (a tap, or "yes" by voice). The model can *propose* an action; it never
/// runs one on its own. [autoRun] actions are the exception: the customer's
/// own words were the confirmation (they said "book now" on a booking screen).
class AgentAction {
  AgentAction({
    required this.id,
    required this.kind,
    required this.label,
    required this.detail,
    required Future<String> Function() run,
    this.autoRun = false,
    this.confirmOnScreen = false,
  }) : _run = run;

  /// Run straight away: the customer explicitly asked for exactly this.
  final bool autoRun;

  /// Running it only opens a summary; the customer confirms there with a tap.
  final bool confirmOnScreen;

  final String id;
  final AgentActionKind kind;

  /// Text on the button, e.g. "Cancel LesEat order".
  final String label;

  /// One line that says exactly what will happen.
  final String detail;
  final Future<String> Function() _run;

  /// The customer's list of active orders is different once this has run.
  bool get changesOrders =>
      kind == AgentActionKind.cancelOrder || kind == AgentActionKind.reorder;

  /// Performs the action and returns a friendly confirmation. Throws on error.
  Future<String> execute() => _run();
}

/// A button that opens a screen in the app.
class AgentLink {
  const AgentLink(this.label, this.route);
  final String label;
  final String route;
}

class AgentReply {
  const AgentReply(
    this.text, {
    this.mood = IbowExpression.neutral,
    this.actions = const [],
    this.links = const [],
  });

  final String text;
  final IbowExpression mood;
  final List<AgentAction> actions;
  final List<AgentLink> links;
}

/// The things Lesly can look up and do, backed by the same authenticated API
/// the rest of the app uses. Orders are exposed to the model only as short
/// references ("o1", "o2") that live on this device for the conversation, so
/// real database ids never appear in the chat or in what the model sees.
class ChatAgentTools {
  ChatAgentTools({
    OrderRemoteDataSource? orders,
    WalletRemoteDataSource? wallet,
    SupportRemoteDataSource? support,
    LeslyBookingBus? bookingBus,
  }) : _ordersOverride = orders,
       _walletOverride = wallet,
       _supportOverride = support,
       _bus = bookingBus ?? LeslyBookingBus.instance;

  final OrderRemoteDataSource? _ordersOverride;
  final WalletRemoteDataSource? _walletOverride;
  final SupportRemoteDataSource? _supportOverride;
  final LeslyBookingBus _bus;
  SupportRemoteDataSource get _support =>
      _supportOverride ?? getIt<SupportRemoteDataSource>();
  OrderRemoteDataSource get _orders =>
      _ordersOverride ?? getIt<OrderRemoteDataSource>();
  WalletRemoteDataSource get _wallet =>
      _walletOverride ?? getIt<WalletRemoteDataSource>();

  final Map<String, OrderDto> _byRef = {};
  final List<AgentAction> _actions = [];
  final List<AgentLink> _links = [];

  /// Actions and links produced since the last [takeSideEffects].
  ({List<AgentAction> actions, List<AgentLink> links}) takeSideEffects() {
    final out = (actions: List.of(_actions), links: List.of(_links));
    _actions.clear();
    _links.clear();
    return out;
  }

  void reset() {
    _byRef.clear();
    _actions.clear();
    _links.clear();
  }

  static bool isActive(OrderDto o) {
    final s = o.status.trim().toLowerCase();
    return s != 'completed' &&
        s != 'delivered' &&
        s != 'cancelled' &&
        s != 'canceled' &&
        s != 'failed';
  }

  static bool isCompleted(OrderDto o) {
    final s = o.status.trim().toLowerCase();
    return s == 'completed' || s == 'delivered';
  }

  /// Loads the latest orders and (re)assigns the on-device references.
  Future<List<MapEntry<String, OrderDto>>> loadOrders() async {
    final response = await _orders.getOrders(perPage: 20);
    _byRef.clear();
    final out = <MapEntry<String, OrderDto>>[];
    for (var i = 0; i < response.data.length; i++) {
      final ref = 'o${i + 1}';
      _byRef[ref] = response.data[i];
      out.add(MapEntry(ref, response.data[i]));
    }
    return out;
  }

  /// What the model (and the local agent) may know about an order. No ids,
  /// phone numbers or addresses.
  Map<String, Object?> summarize(String ref, OrderDto o) {
    final service = OrderServiceLabels.labelForOrder(o);
    final driver = DriverInfo.fromOrder(o);
    final created = DateTime.tryParse(o.createdAt ?? '')?.toLocal();
    return {
      'ref': ref,
      'service': service,
      'status': o.status,
      'status_text': OrderProgress.of(
        service: service,
        status: o.status,
        scheduledAt: o.scheduledAt,
      ).headline,
      'total_php': o.effectiveTotalAmount,
      if (created != null) 'date': DateFormat('MMM d, h:mm a').format(created),
      'payment_method': o.paymentMethod,
      'payment_status': o.paymentStatus,
      'items': [
        for (final i in o.effectiveItems.take(4)) '${i.name} x${i.quantity}',
      ],
      if (driver != null) 'driver_first_name': driver.name.split(' ').first,
      if (driver?.rating != null) 'driver_rating': driver!.rating,
      'can_cancel': isActive(o) && canCustomerCancelOrderStatus(o.status),
      'can_reorder': isCompleted(o),
    };
  }

  // ---- tools the model can call ------------------------------------------

  Future<Map<String, Object?>> getOrders({
    String filter = 'recent',
    int limit = 5,
  }) async {
    final all = await loadOrders();
    final picked = all
        .where((e) {
          switch (filter) {
            case 'active':
              return isActive(e.value);
            case 'completed':
              return isCompleted(e.value);
            default:
              return true;
          }
        })
        .take(limit.clamp(1, 10))
        .toList();
    return {
      'count': picked.length,
      'orders': [for (final e in picked) summarize(e.key, e.value)],
    };
  }

  Future<Map<String, Object?>> getWalletBalance() async {
    final wallet = await _wallet.getMyWallet();
    return {'balance_php': wallet.balance, 'currency': wallet.currency};
  }

  Future<Map<String, Object?>> getWalletTransactions({int limit = 5}) async {
    final list = await _wallet.getMyTransactions();
    final picked = list.take(limit.clamp(1, 10));
    suggestOpenScreen('transactions');
    return {
      'count': picked.length,
      'transactions': [
        for (final t in picked)
          {
            'type': t.type,
            'amount_php': t.amount,
            if (t.description != null) 'description': t.description,
            if (t.status != null) 'status': t.status,
            if (DateTime.tryParse(t.createdAt) != null)
              'date': DateFormat('MMM d, h:mm a')
                  .format(DateTime.parse(t.createdAt).toLocal()),
          },
      ],
    };
  }

  static const _bookingScreens = {
    'ride': 'LesRide',
    'delivery': 'LesGo',
    'transport': 'LesTransport',
    'food': 'LesEat',
    'shop': 'LesBuy',
  };

  /// Opens a booking screen. The customer pins the addresses (or picks the
  /// food/items) there; Lesly never enters an address.
  Map<String, Object?> startBooking(String service) {
    final name = _bookingScreens[service];
    if (name == null) return {'error': 'Unknown service.'};
    suggestOpenScreen(service);
    final pinFlow = service == 'ride' || service == 'delivery' || service == 'transport';
    return {
      'ok': true,
      'opened': name,
      'note': pinFlow
          ? 'The $name screen is opening. Ask the customer to pin pickup and drop-off and check the fare, then say "book now".'
          : 'The $name screen is opening. Ask the customer to choose what they want and check out there.',
    };
  }

  /// The customer said "book now": press Book on the open booking screen.
  Map<String, Object?> confirmBooking() {
    final target = _bus.active;
    if (target == null) {
      return {
        'error':
            'No booking screen is open. Use start_booking first, then the customer pins the addresses.',
      };
    }
    final missing = target.readiness?.call();
    if (missing != null) return {'error': missing};
    _actions.add(_bookNowAction(target));
    return {
      'status': 'booking_placed_by_customer_request',
      'note': 'The Book button of ${target.service} is being pressed now. Say you are booking it.',
    };
  }

  static const _reportCategories = [
    'order_issue', 'payment_issue', 'driver_complaint', 'app_bug',
    'refund_request', 'account_issue', 'general_inquiry', 'other',
  ];

  /// Offers to file a support report. Nothing is sent until they confirm.
  Map<String, Object?> requestReport({
    required String subject,
    required String description,
    String category = 'general_inquiry',
  }) {
    if (subject.trim().isEmpty || description.trim().isEmpty) {
      return {'error': 'Ask the customer what happened first.'};
    }
    _actions.add(_reportAction(
      subject.trim(),
      description.trim(),
      _reportCategories.contains(category) ? category : 'other',
    ));
    return {
      'status': 'awaiting_user_confirmation',
      'note': 'A Send report button was shown. Ask the customer to confirm. Do not say it is sent yet.',
    };
  }

  Map<String, Object?> requestCancelOrder(String ref, {String? reason}) {
    final order = _byRef[ref];
    if (order == null) {
      return {'error': 'Unknown order reference. Call get_orders first.'};
    }
    if (!(isActive(order) && canCustomerCancelOrderStatus(order.status))) {
      return {'error': 'This order can no longer be cancelled.'};
    }
    _actions.add(_cancelAction(order, reason));
    return {
      'status': 'awaiting_user_confirmation',
      'note':
          'A Cancel button was shown to the customer. Tell them to tap it to confirm. Do not say it is cancelled yet.',
    };
  }

  Map<String, Object?> requestReorder(String ref) {
    final order = _byRef[ref];
    if (order == null) {
      return {'error': 'Unknown order reference. Call get_orders first.'};
    }
    if (!isCompleted(order)) {
      return {'error': 'Only completed orders can be ordered again.'};
    }
    _actions.add(_reorderAction(order));
    return {
      'status': 'awaiting_user_confirmation',
      'note':
          'An Order again button was shown to the customer. Tell them to tap it to confirm. Do not say it is placed yet.',
    };
  }

  static const Map<String, AgentLink> _screens = {
    'ride': AgentLink('Open LesRide', BookingRoutes.lesride),
    'delivery': AgentLink('Open LesGo', BookingRoutes.lesgo),
    'food': AgentLink('Open LesEat', BookingRoutes.leseat),
    'shop': AgentLink('Open LesBuy', BookingRoutes.lesbuy),
    'transport': AgentLink('Open LesTransport', BookingRoutes.lesport),
    'wallet': AgentLink('Open LesPay', MainRoutes.lespay),
    'orders': AgentLink('Order History', MainRoutes.orderHistory),
    'transactions': AgentLink('Transactions', MainRoutes.transactions),
    'offers': AgentLink('See offers', MainRoutes.offers),
    'missions': AgentLink('See missions', MainRoutes.missions),
    'support': AgentLink('Support tickets', MainRoutes.supportTickets),
  };

  Map<String, Object?> suggestOpenScreen(String screen) {
    final link = _screens[screen];
    if (link == null) return {'error': 'Unknown screen.'};
    if (!_links.any((l) => l.route == link.route)) _links.add(link);
    return {
      'ok': true,
      'note': 'A button to open it was shown to the customer.',
    };
  }

  void addLinks(Iterable<String> screens) {
    for (final s in screens) {
      suggestOpenScreen(s);
    }
  }

  /// Dispatches a model tool call.
  Future<Map<String, Object?>> execute(
    String name,
    Map<String, Object?> args,
  ) async {
    try {
      switch (name) {
        case 'get_orders':
          return await getOrders(
            filter: (args['filter'] as String?) ?? 'recent',
            limit: (args['limit'] as num?)?.toInt() ?? 5,
          );
        case 'get_wallet_balance':
          return await getWalletBalance();
        case 'get_wallet_transactions':
          return await getWalletTransactions(
            limit: (args['limit'] as num?)?.toInt() ?? 5,
          );
        case 'start_booking':
          return startBooking('${args['service'] ?? ''}');
        case 'confirm_booking':
          return confirmBooking();
        case 'request_report':
          return requestReport(
            subject: '${args['subject'] ?? ''}',
            description: '${args['description'] ?? ''}',
            category: '${args['category'] ?? 'general_inquiry'}',
          );
        case 'request_cancel_order':
          return requestCancelOrder(
            '${args['order_ref'] ?? ''}',
            reason: args['reason'] as String?,
          );
        case 'request_reorder':
          return requestReorder('${args['order_ref'] ?? ''}');
        case 'suggest_open_screen':
          return suggestOpenScreen('${args['screen'] ?? ''}');
      }
      return {'error': 'Unknown tool.'};
    } catch (e) {
      return {
        'error': ApiErrorMapper.message(
          e,
          fallbackEn: 'Could not complete that.',
        ),
      };
    }
  }

  // ---- actions ------------------------------------------------------------

  AgentAction cancelActionFor(String ref, {bool filipino = false}) =>
      _cancelAction(_byRef[ref]!, null, filipino: filipino);
  AgentAction reorderActionFor(String ref, {bool filipino = false}) =>
      _reorderAction(_byRef[ref]!, filipino: filipino);

  AgentAction _cancelAction(
    OrderDto order,
    String? reason, {
    bool filipino = false,
  }) {
    final service = OrderServiceLabels.labelForOrder(order);
    final total = Money.format(order.effectiveTotalAmount);
    return AgentAction(
      id: 'cancel-${order.id}',
      kind: AgentActionKind.cancelOrder,
      label: filipino ? 'Oo, i-cancel' : 'Yes, cancel it',
      detail: filipino
          ? 'I-cancel ang $service order mo • $total?'
          : 'Cancel your $service order • $total?',
      run: () async {
        final res = await _orders.cancelOrder(
          order.id,
          (reason == null || reason.trim().isEmpty)
              ? 'Cancelled by customer via Lesly'
              : reason.trim(),
        );
        if (!res.success) throw Exception('Cancel failed');
        return filipino
            ? 'Tapos na. Na-cancel ang $service order mo.'
            : 'Done. Your $service order was cancelled.';
      },
    );
  }

  AgentAction _reorderAction(OrderDto order, {bool filipino = false}) {
    final service = OrderServiceLabels.labelForOrder(order);
    final total = Money.format(order.effectiveTotalAmount);
    final first = order.effectiveItems.isNotEmpty
        ? order.effectiveItems.first.name
        : null;
    return AgentAction(
      id: 'reorder-${order.id}',
      kind: AgentActionKind.reorder,
      label: filipino ? 'Order ulit' : 'Order again',
      detail:
          '${first != null ? '$first • ' : ''}$service • $total ${filipino ? 'ay io-order ulit.' : 'will be placed again.'}',
      run: () async {
        final res = await _orders.reorderOrder(order.id);
        if (!res.success) throw Exception('Reorder failed');
        return filipino
            ? 'Na-order na! Hinihintay na lang ang kumpirmasyon ng $service order mo.'
            : 'Placed! Your $service order is on its way to being confirmed.';
      },
    );
  }

  AgentAction? bookNowActionIfReady({bool filipino = false}) {
    final target = _bus.active;
    if (target == null || target.readiness?.call() != null) return null;
    return _bookNowAction(target, filipino: filipino);
  }

  AgentAction _bookNowAction(
    LeslyBookingTarget target, {
    bool filipino = false,
  }) {
    return AgentAction(
      id: 'book-${target.service}-${DateTime.now().millisecondsSinceEpoch}',
      kind: AgentActionKind.bookNow,
      label: filipino ? 'I-book na' : 'Book now',
      detail: filipino
          ? 'I-book ang ${target.service} gamit ang detalye sa screen.'
          : 'Book this ${target.service} with the details on screen.',
      autoRun: true,
      confirmOnScreen: target.confirmOnScreen,
      run: () async {
        await target.book();
        if (target.confirmOnScreen) {
          return filipino
              ? 'Sundan ang ${target.service} screen para sa susunod na hakbang.'
              : 'Follow the ${target.service} screen for the next step.';
        }
        return filipino
            ? 'Bino-book na ang ${target.service} mo. Sundan ang screen para sa bayad o paghahanap ng rider.'
            : 'Booking your ${target.service} now. Follow the screen for payment or rider search.';
      },
    );
  }

  AgentAction reportActionFor(String description) => _reportAction(
    'Report from Lesly',
    description,
    'general_inquiry',
  );

  AgentAction _reportAction(String subject, String description, String category) {
    return AgentAction(
      id: 'report-${DateTime.now().millisecondsSinceEpoch}',
      kind: AgentActionKind.report,
      label: 'Send report',
      detail: 'Send this to LeSgo support: "$subject"',
      run: () async {
        await _support.createTicket(
          CreateTicketDto(
            subject: subject.length > 120 ? '${subject.substring(0, 117)}...' : subject,
            description: description,
            category: category,
          ),
        );
        return 'Sent. Our support team will reply in Support Tickets.';
      },
    );
  }

  // ---- model tool declarations -------------------------------------------

  static List<Tool> get declarations => [
    Tool(
      functionDeclarations: [
        FunctionDeclaration(
          'get_orders',
          "Look up the signed-in customer's orders. Use this for any question about an order's status, items, total, driver or history.",
          Schema.object(
            properties: {
              'filter': Schema.enumString(
                enumValues: ['active', 'recent', 'completed'],
                description:
                    'active = still in progress; recent = newest first; completed = delivered.',
              ),
              'limit': Schema.integer(
                description: 'How many orders, 1 to 10. Default 5.',
              ),
            },
          ),
        ),
        FunctionDeclaration(
          'get_wallet_balance',
          "Get the customer's LesPay wallet balance in pesos.",
          Schema.object(properties: {}),
        ),
        FunctionDeclaration(
          'get_wallet_transactions',
          "List the customer's latest LesPay transactions (top-ups, payments, refunds).",
          Schema.object(
            properties: {
              'limit': Schema.integer(
                description: 'How many, 1 to 10. Default 5.',
              ),
            },
          ),
        ),
        FunctionDeclaration(
          'start_booking',
          'Open a booking screen for a new order. The customer pins addresses or picks items there; never ask them to say an address.',
          Schema.object(
            properties: {
              'service': Schema.enumString(
                enumValues: _bookingScreens.keys.toList(),
                description:
                    'ride = LesRide, delivery = LesGo parcel, transport = LesTransport cargo, food = LesEat, shop = LesBuy.',
              ),
            },
            requiredProperties: ['service'],
          ),
        ),
        FunctionDeclaration(
          'confirm_booking',
          'Press Book on the booking screen that is open. Call ONLY when the customer explicitly says to book now (e.g. "book now", "i-book na").',
          Schema.object(properties: {}),
        ),
        FunctionDeclaration(
          'request_report',
          'Offer to send a report or complaint to LeSgo support. Shows a Send report button; nothing is sent until the customer confirms.',
          Schema.object(
            properties: {
              'subject': Schema.string(description: 'Short title, under 80 characters.'),
              'description': Schema.string(description: "What happened, in the customer's words."),
              'category': Schema.enumString(
                enumValues: _reportCategories,
                description: 'Best matching category.',
              ),
            },
            requiredProperties: ['subject', 'description'],
          ),
        ),
        FunctionDeclaration(
          'request_cancel_order',
          'Offer to cancel an active order. Shows the customer a Cancel button; the order is only cancelled if they tap it. Call get_orders first to get the order_ref.',
          Schema.object(
            properties: {
              'order_ref': Schema.string(
                description: 'The ref from get_orders, like "o1".',
              ),
              'reason': Schema.string(
                description: "The customer's reason, if they gave one.",
              ),
            },
            requiredProperties: ['order_ref'],
          ),
        ),
        FunctionDeclaration(
          'request_reorder',
          'Offer to place a completed order again. Shows an Order again button; nothing is placed unless the customer taps it. Call get_orders first.',
          Schema.object(
            properties: {
              'order_ref': Schema.string(
                description: 'The ref from get_orders, like "o2".',
              ),
            },
            requiredProperties: ['order_ref'],
          ),
        ),
        FunctionDeclaration(
          'suggest_open_screen',
          'Show a button that opens a screen. Use it to help the customer start a new booking (ride, delivery, food, shop, transport) or reach wallet, orders, offers, missions or support.',
          Schema.object(
            properties: {
              'screen': Schema.enumString(
                enumValues: _screens.keys.toList(),
                description: 'Which screen to offer.',
              ),
            },
            requiredProperties: ['screen'],
          ),
        ),
      ],
    ),
  ];
}

/// Understands the common requests without any cloud model, using the same
/// tools. This is what keeps Lesly useful when the AI key is missing or
/// rate limited, and it makes the actions fully predictable.
class ChatAgent {
  ChatAgent([ChatAgentTools? tools]) : tools = tools ?? ChatAgentTools();

  final ChatAgentTools tools;

  static const _namedServices = {
    'lesride': 'ride',
    'lesgo': 'delivery',
    'leseat': 'food',
    'lesbuy': 'shop',
    'lestransport': 'transport',
    'lesport': 'transport',
  };

  static String? _namedService(String text) {
    for (final entry in _namedServices.entries) {
      if (text.contains(entry.key)) return entry.value;
    }
    return null;
  }

  static bool _has(String t, List<String> words) => words.any(t.contains);

  /// Returns null when the message isn't one of the things the agent handles.
  Future<AgentReply?> handle(String message) async {
    final t = message.toLowerCase().trim();
    final fil = LeslyLanguage.isFilipino(t);
    if (LeslyLanguage.isHowTo(t)) {
      // A question about how something works must never start it.
      final explained = _explain(t, fil);
      if (explained != null) return explained;
    }
    try {
      if (LeslyBookNow.matches(t)) return _bookNow(fil);
      // "Don't book it", "book it later": never act, and say so.
      if (LeslyBookNow.mentions(t)) return _notBooked(fil);
      if (_has(t, [
        'transaction',
        'transactions',
        'lespay history',
        'wallet history',
        'top-up history',
        'top up history',
        'mga bayad',
      ])) {
        return await _transactions(fil);
      }
      if (LeslyCancel.mentions(t)) {
        if (LeslyCancel.refused(t)) return _notCancelled(fil);
        // Questions and complaints about a cancellation are answered further
        // up the chain, never with a cancel button or a tracking summary.
        return LeslyCancel.requested(t) ? await _cancel(fil) : null;
      }
      if (_has(t, _reorderWords)) {
        return await _reorder(_namedService(t), fil);
      }
      if (_has(t, [
        'balance',
        'how much is in my',
        'magkano ang lespay',
        'magkano ang wallet',
        'ilan ang lespay',
        'laman ng wallet',
        'laman ng lespay',
      ])) {
        return await _balance(fil);
      }
      if (_wantsBooking(t)) {
        return _book(t, fil);
      }
      if (_has(t, [
        'where is my order',
        'where is my',
        'track',
        'order status',
        'status of my',
        'saan na',
        'nasaan na',
        'asan na',
        'nasan na',
        'asan yung',
        'nasan yung',
        'my order',
      ])) {
        return await _track(fil);
      }
      if (_has(t, [
        'recent orders',
        'last order',
        'previous order',
        'order history',
        'past orders',
      ])) {
        return await _recent(fil);
      }
      if (_has(t, ['voucher', 'promo', 'discount', 'offers', 'mission'])) {
        tools.addLinks(['offers', 'missions']);
        final fx = tools.takeSideEffects();
        return AgentReply(
          fil
              ? 'Ito ang mga offer at mission mo. Tingnan ang eligibility at expiry ng bawat isa.'
              : 'Here are your offers and missions. Check each one for eligibility and expiry.',
          mood: IbowExpression.happy,
          links: fx.links,
        );
      }
    } catch (e) {
      return AgentReply(
        fil
            ? 'Pasensya na, hindi ko maabot ang mga order mo ngayon. Subukan ulit maya-maya.'
            : "Sorry, I couldn't reach your orders right now. Please try again in a moment.",
        mood: IbowExpression.sad,
      );
    }
    return null;
  }

  static const _cancelWords = ['cancel', 'kansel', 'ikansela'];

  static const _reorderWords = [
    'order again',
    'reorder',
    're-order',
    'repeat my order',
    'same order',
    'ulitin',
    'order ulit',
  ];

  static bool _wantsBooking(String t) =>
      RegExp(r'\bbook\b').hasMatch(t) ||
      _has(t, [
        'pa-book',
        'magpa-book',
        'place an order',
        'place a new order',
        'place my order',
        'start an order',
        'order food',
        'i want to order',
        'gusto kong mag-order',
        'need a ride',
        'pa-deliver',
        'padala',
        'sakay',
      ]);

  /// Steps for "how do I ..." questions, with a button to the right screen.
  AgentReply? _explain(String t, bool fil) {
    final String text;
    final List<String> screens;
    if (_has(t, _cancelWords)) {
      text = fil
          ? 'Para mag-cancel, buksan ang order sa Order History at pindutin ang Cancel habang puwede pa. O sabihin mo lang na "i-cancel ang order ko".'
          : 'To cancel, open the order in Order History and tap Cancel while it is still allowed. Or just tell me "cancel my order".';
      screens = ['orders'];
    } else if (_has(t, _reorderWords)) {
      text = fil
          ? 'Para umorder ulit, buksan ang natapos na order sa Order History. O sabihin mo lang na "order ulit".'
          : 'To order again, open a completed order in Order History. Or just tell me "order again".';
      screens = ['orders'];
    } else if (_wantsBooking(t)) {
      final named = _bookingServices(t);
      text = fil
          ? 'Para mag-book: buksan ang service, i-pin ang pickup at drop-off o pumili ng items, tingnan ang presyo, tapos sabihin ang "book now".'
          : 'To book: open the service, pin pickup and drop-off or pick your items, check the price, then say "book now".';
      screens = named.length == 1
          ? named
          : ['ride', 'delivery', 'food', 'shop', 'transport'];
    } else {
      return null;
    }
    tools.addLinks(screens);
    return AgentReply(text, links: tools.takeSideEffects().links);
  }

  AgentReply _notBooked(bool fil) => AgentReply(
    fil
        ? 'Sige, wala akong bino-book. Sabihin ang "book now" kapag gusto mo nang ituloy.'
        : 'Okay, I have not booked anything. Say "book now" when you want me to place it.',
  );

  AgentReply _notCancelled(bool fil) => AgentReply(
    fil ? 'Sige, wala akong ika-cancel.' : 'Okay, I will not cancel anything.',
  );

  AgentReply _bookNow(bool fil) {
    final action = tools.bookNowActionIfReady(filipino: fil);
    if (action == null) {
      final target = LeslyBookingBus.instance.active;
      final missing = target?.readiness?.call();
      return AgentReply(
        missing ??
            (fil
                ? 'Magbukas muna ng booking. Sabihin ang kailangan mo, gaya ng "book a ride", i-pin ang address, tapos sabihin ang "book now".'
                : 'Open a booking first. Tell me what you need, like "book a ride" or "send a parcel", then pin the addresses and say "book now".'),
        mood: IbowExpression.neutral,
      );
    }
    return AgentReply(
      action.confirmOnScreen
          ? (fil
                ? 'Binubuksan ko ang booking summary. I-tap ang Book doon para ituloy.'
                : 'Opening your booking summary. Tap Book there to place it.')
          : (fil ? 'Bino-book ko na.' : 'Booking it now.'),
      mood: IbowExpression.happy,
      actions: [action],
    );
  }

  Future<AgentReply> _transactions(bool fil) async {
    final result = await tools.getWalletTransactions(limit: 3);
    final list = (result['transactions'] as List).cast<Map<String, Object?>>();
    final links = tools.takeSideEffects().links;
    if (list.isEmpty) {
      return AgentReply(
        fil
            ? 'Wala ka pang LesPay transaction.'
            : 'You have no LesPay transactions yet.',
        links: links,
      );
    }
    final lines = [
      for (final t in list)
        '• ${t['type'] == 'credit' ? '+' : '-'}${Money.format((t['amount_php'] as num).toDouble())} ${t['description'] ?? ''}'.trimRight(),
    ];
    return AgentReply(
      '${fil ? 'Ang mga huli mong LesPay transaction' : 'Your latest LesPay transactions'}:\n${lines.join('\n')}',
      mood: IbowExpression.happy,
      links: links,
    );
  }

  Future<AgentReply> _track(bool fil) async {
    final all = await tools.loadOrders();
    final active = all.where((e) => ChatAgentTools.isActive(e.value)).toList();
    if (active.isEmpty) {
      final last = all.isEmpty ? null : all.first;
      var tail = '';
      if (last != null) {
        final service = OrderServiceLabels.labelForOrder(last.value);
        final total = Money.format(last.value.effectiveTotalAmount);
        final status = OrderProgress.of(
          service: service,
          status: last.value.status,
        ).headline.toLowerCase();
        tail = fil
            ? ' Ang huli mong order ($service, $total): $status.'
            : ' Your latest order ($service, $total) is $status.';
      }
      tools.addLinks(['orders']);
      return AgentReply(
        fil
            ? 'Wala kang active na order ngayon.$tail'
            : "You don't have any active orders right now.$tail",
        mood: IbowExpression.neutral,
        links: tools.takeSideEffects().links,
      );
    }
    final lines = <String>[];
    for (final e in active.take(3)) {
      final s = tools.summarize(e.key, e.value);
      final driver = s['driver_first_name'] != null
          ? ' Driver: ${s['driver_first_name']}.'
          : '';
      lines.add('• ${s['service']}: ${s['status_text']}.$driver');
    }
    final more = active.length > 3
        ? '\n+${active.length - 3} ${fil ? 'pang active' : 'more active'}.'
        : '';
    final heading = fil
        ? (active.length == 1
              ? 'Ito ang active order mo'
              : 'Ito ang mga active order mo')
        : (active.length == 1
              ? 'Here is your active order'
              : 'Here are your active orders');
    return AgentReply(
      '$heading:\n${lines.join('\n')}$more',
      mood: IbowExpression.happy,
      links: [const AgentLink('Order History', MainRoutes.orderHistory)],
    );
  }

  Future<AgentReply> _recent(bool fil) async {
    final all = await tools.loadOrders();
    if (all.isEmpty) {
      tools.addLinks(['ride', 'food']);
      return AgentReply(
        fil
            ? 'Wala ka pang order. Gusto mo bang magsimula?'
            : "You haven't placed any orders yet. Want to start one?",
        links: tools.takeSideEffects().links,
      );
    }
    final lines = <String>[];
    for (final e in all.take(3)) {
      final s = tools.summarize(e.key, e.value);
      lines.add(
        '• ${s['service']} ${s['date'] ?? ''}: ${Money.format(e.value.effectiveTotalAmount)}, ${s['status_text']}',
      );
    }
    return AgentReply(
      '${fil ? 'Ang mga huli mong order' : 'Your latest orders'}:\n${lines.join('\n')}',
      links: [const AgentLink('Order History', MainRoutes.orderHistory)],
    );
  }

  Future<AgentReply> _cancel(bool fil) async {
    final all = await tools.loadOrders();
    final cancellable = all
        .where(
          (e) =>
              ChatAgentTools.isActive(e.value) &&
              canCustomerCancelOrderStatus(e.value.status),
        )
        .toList();
    if (cancellable.isEmpty) {
      return AgentReply(
        fil
            ? 'Wala kang order na puwedeng i-cancel ngayon.'
            : "You don't have an order that can be cancelled right now.",
        mood: IbowExpression.sad,
      );
    }
    final actions = [
      for (final e in cancellable.take(3))
        tools.cancelActionFor(e.key, filipino: fil),
    ];
    return AgentReply(
      actions.length == 1
          ? (fil
                ? 'Puwede kong i-cancel ito. I-tap ang button para kumpirmahin.'
                : 'I can cancel this one for you. Tap the button to confirm.')
          : (fil
                ? 'Aling order ang i-cancel ko? I-tap ang tinutukoy mo.'
                : 'Which order should I cancel? Tap the one you mean.'),
      mood: IbowExpression.surprised,
      actions: actions,
    );
  }

  Future<AgentReply> _reorder(String? service, bool fil) async {
    final all = await tools.loadOrders();
    for (final entry in all) {
      final order = entry.value;
      if (!ChatAgentTools.isCompleted(order)) continue;
      final name = OrderServiceLabels.labelForOrder(order);
      if (service != null && _namedServices[name.toLowerCase()] != service) {
        continue;
      }
      return AgentReply(
        fil
            ? 'Gusto mo ulit ang parehong $name order? I-tap ang button para i-order.'
            : 'Want the same $name order again? Tap the button to place it.',
        mood: IbowExpression.happy,
        actions: [tools.reorderActionFor(entry.key, filipino: fil)],
      );
    }

    if (service != null) tools.addLinks([service]);
    return AgentReply(
      fil
          ? 'Wala pa akong makitang natapos na order na uulitin.'
          : "I couldn't find a completed order to repeat yet.",
      mood: IbowExpression.sad,
      links: tools.takeSideEffects().links,
    );
  }

  Future<AgentReply> _balance(bool fil) async {
    final b = await tools.getWalletBalance();
    final amount = Money.format((b['balance_php'] as num).toDouble());
    tools.addLinks(['wallet']);
    return AgentReply(
      fil
          ? 'Ang LesPay balance mo ay $amount.'
          : 'Your LesPay balance is $amount.',
      mood: IbowExpression.happy,
      links: tools.takeSideEffects().links,
    );
  }

  static List<String> _bookingServices(String t) {
    final named = _namedService(t);
    return [
      if (named != null)
        named
      else ...[
        if (_has(t, ['ride', 'tricycle', 'angkas', 'sakay', 'habal'])) 'ride',
        if (_has(t, ['food', 'pagkain', 'restaurant', 'meal'])) 'food',
        if (_has(t, ['grocery', 'shopping', 'bili', 'store'])) 'shop',
        if (_has(t, ['cargo', 'truck', 'lipat']))
          'transport'
        else if (_has(t, ['parcel', 'deliver', 'padala', 'package']))
          'delivery',
      ],
    ];
  }

  AgentReply _book(String t, bool fil) {
    final screens = _bookingServices(t);
    tools.addLinks(
      screens.isEmpty
          ? ['ride', 'delivery', 'food', 'shop', 'transport']
          : screens,
    );
    final links = tools.takeSideEffects().links;
    return AgentReply(
      screens.length != 1
          ? (fil
                ? 'Aling service ang kailangan mo? Pumili sa ibaba.'
                : 'Which service do you need? Pick one below.')
          : (screens.first == 'food' || screens.first == 'shop')
          ? (fil
                ? 'Binubuksan ko na. Pumili ng gusto mo, tapos mag-check out.'
                : 'Opening it now. Pick what you want, then check out when ready.')
          : (fil
                ? 'Binubuksan ko na. I-pin ang pickup at drop-off, tingnan ang pamasahe, tapos sabihin ang "book now".'
                : 'Opening it now. Pin your pickup and drop-off, check the fare, then say "book now".'),
      mood: IbowExpression.happy,
      links: links,
    );
  }
}
