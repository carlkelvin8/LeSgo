import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lezgo_rider/core/di/injection.dart';
import 'package:lezgo_rider/core/network/dio_client.dart';
import 'package:lezgo_rider/presentation/provider/auth/rider_auth_provider.dart';
import 'package:lezgo_rider/presentation/provider/main/merchantside/merchant_wallet_provider.dart';

class _Client implements DioClient {
  _Client(this.dio);
  @override
  final Dio dio;
  @override
  void initialize() {}
}

class _Auth extends RiderAuthNotifier {
  _Auth() {
    loginAs(5);
  }

  void loginAs(int id) {
    state = RiderAuthState(
      isLoggedIn: true,
      user: RiderUser(
        id: id,
        name: 'Store $id',
        email: 'store$id@example.test',
        role: 'partner_admin',
        partnerId: id,
      ),
    );
  }
}

/// Fake LesGo API: answers by path, records every request.
class _Api {
  final requests = <RequestOptions>[];
  final balances = <int, String>{5: '0.00', 6: '75.00'};
  int currentUser = 5;
  bool topUpPaid = false;
  bool failTransactions = false;
  bool failSummary = false;
  final credits = <Map<String, dynamic>>[];

  void handle(RequestOptions r, RequestInterceptorHandler h) {
    requests.add(r);
    Response<dynamic> ok(dynamic data, [int code = 200]) =>
        Response(requestOptions: r, statusCode: code, data: data);
    DioException fail(int code, String message) => DioException(
          requestOptions: r,
          type: DioExceptionType.badResponse,
          response: Response(
            requestOptions: r,
            statusCode: code,
            data: {'success': false, 'message': message},
          ),
        );

    switch (r.path) {
      case '/v1/wallets/my/wallet':
        h.resolve(ok({
          'success': true,
          'data': {'balance': balances[currentUser]},
        }));
      case '/v1/wallets/my/transactions':
        if (failTransactions) {
          h.reject(fail(500, 'History unavailable'));
        } else {
          h.resolve(ok({'success': true, 'data': credits}));
        }
      case '/v1/merchant/withdrawals/summary':
        if (failSummary) {
          h.reject(fail(500, 'Summary unavailable'));
        } else {
          final b = double.parse(balances[currentUser]!);
          h.resolve(ok({
            'success': true,
            'data': {
              'total_balance': b,
              'available_balance': b,
              'pending_withdrawals': 0,
              'total_withdrawn': 0,
              'pending_count': 0,
              'currency': 'PHP',
              'min_withdrawal_amount': 100,
              'max_withdrawal_amount': 999999.99,
            },
          }));
        }
      case '/v1/wallets/my/topup':
        final body = Map<String, dynamic>.from(r.data as Map);
        if (body['gateway_reference'] == null) {
          h.resolve(ok({
            'success': true,
            'data': {
              'invoice_id': 'cs_test_1',
              'invoice_url': 'https://checkout.paymongo.com/cs_test_1',
            },
          }, 201));
        } else if (!topUpPaid) {
          h.reject(fail(402, 'Payment is not completed yet.'));
        } else {
          balances[currentUser] = '500.00';
          credits.add({
            'id': 1,
            'type': 'credit',
            'amount': 500,
            'description': 'LesPay top-up via PayMongo',
            'created_at': '2026-11-29 10:00:00',
          });
          h.resolve(ok({
            'success': true,
            'data': {'balance': '500.00'},
          }));
        }
      default:
        h.reject(fail(404, 'Not found'));
    }
  }

  int confirms() => requests
      .where((r) =>
          r.path == '/v1/wallets/my/topup' &&
          (r.data as Map)['gateway_reference'] != null)
      .length;
}

void main() {
  late _Api api;
  late ProviderContainer container;

  setUp(() {
    api = _Api();
    final dio = Dio();
    dio.interceptors.add(InterceptorsWrapper(onRequest: api.handle));
    getIt.registerSingleton<DioClient>(_Client(dio));
    container = ProviderContainer(
      overrides: [riderAuthProvider.overrideWith((ref) => _Auth())],
    );
  });

  tearDown(() async {
    container.dispose();
    await getIt.reset();
  });

  Future<MerchantWalletNotifier> loaded() async {
    final notifier = container.read(merchantWalletProvider.notifier);
    await notifier.loadWallet();
    return notifier;
  }

  test('paid top-up is confirmed with the server and shows in balance and history',
      () async {
    final notifier = await loaded();
    expect(container.read(merchantWalletProvider).balance, 0);

    final checkout = await notifier.startTopUp(500);
    expect(checkout.invoiceId, 'cs_test_1');

    // Merchant comes back before PayMongo settles: still pending, no error.
    await notifier.loadWallet(silent: true);
    expect(api.confirms(), 1);
    expect(container.read(merchantWalletProvider).balance, 0);
    expect(container.read(merchantWalletProvider).error, isNull);

    // Paid: the next refresh confirms it and the wallet shows the money.
    api.topUpPaid = true;
    await notifier.loadWallet(silent: true);
    final state = container.read(merchantWalletProvider);
    expect(api.confirms(), 2);
    expect(state.balance, 500);
    expect(state.availableBalance, 500);
    expect(state.transactions, hasLength(1));
    expect(state.transactions.first['description'], 'LesPay top-up via PayMongo');

    // Confirmed once: later refreshes do not ask again.
    await notifier.loadWallet(silent: true);
    expect(api.confirms(), 2);
  });

  test('balance still loads when history or the withdrawal summary fails',
      () async {
    api.balances[5] = '320.50';
    api.failSummary = true;
    var notifier = await loaded();
    var state = container.read(merchantWalletProvider);
    expect(state.balance, 320.5);
    expect(state.availableBalance, 320.5);
    expect(state.error, isNull);

    api.failTransactions = true;
    await notifier.loadWallet();
    state = container.read(merchantWalletProvider);
    expect(state.balance, 320.5);
    expect(state.error, isNotNull);
    expect(state.isLoading, isFalse);
  });

  test('switching store accounts does not show the previous store balance',
      () async {
    api.balances[5] = '900.00';
    await loaded();
    expect(container.read(merchantWalletProvider).balance, 900);

    api.currentUser = 6;
    (container.read(riderAuthProvider.notifier) as _Auth).loginAs(6);
    final fresh = container.read(merchantWalletProvider);
    expect(fresh.balance, isNot(900));
    await container.read(merchantWalletProvider.notifier).loadWallet();
    expect(container.read(merchantWalletProvider).balance, 75);
  });
}
