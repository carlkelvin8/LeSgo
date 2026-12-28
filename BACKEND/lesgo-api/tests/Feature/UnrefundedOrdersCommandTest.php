<?php

namespace Tests\Feature;

use App\Models\Order;
use App\Models\Payment;
use App\Models\PaymentRefund;
use App\Models\User;
use App\Services\OrderCancellationService;
use App\Services\OrderWalletPaymentService;
use App\Services\WalletService;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Bus;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

class UnrefundedOrdersCommandTest extends TestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        Bus::fake();
    }

    public function test_a_wallet_payment_that_never_came_back_is_listed_with_the_admin_who_cancelled(): void
    {
        $admin = User::factory()->create();
        $order = $this->walletOrder();
        $this->cancelWithoutRefund($order, $admin);

        $this->assertListed([[$order->id, 'customer (LesPay wallet)', $order->customer_id, '137.50', 'never refunded', "admin #{$admin->id}", '']]);
    }

    public function test_a_rider_hold_counts_only_what_is_still_held(): void
    {
        $order = $this->order();
        $rider = $this->hold($order, 60);
        WalletService::credit($rider, 60, "Refund for cancelled order #{$order->id} (charge #1)", Order::class, $order->id);
        WalletService::debit($rider, 35, "Shipping fee hold for order #{$order->id}", Order::class, $order->id);
        WalletService::credit($rider, 5, "Hold adjustment for order #{$order->id} (actual fare lower than estimate)", Order::class, $order->id);
        $this->cancelWithoutRefund($order);

        $this->assertListed([[$order->id, 'rider (fee hold)', $rider->id, '30.00', 'never refunded', 'not recorded', '']]);
    }

    public function test_customer_and_rider_of_one_order_are_listed_separately(): void
    {
        $order = $this->walletOrder();
        $rider = $this->hold($order, 20);
        $this->cancelWithoutRefund($order);

        $this->assertListed([
            [$order->id, 'customer (LesPay wallet)', $order->customer_id, '137.50', 'never refunded', 'not recorded', ''],
            [$order->id, 'rider (fee hold)', $rider->id, '20.00', 'never refunded', 'not recorded', ''],
        ]);
    }

    public function test_gateway_payments_are_listed_until_their_refund_is_completed(): void
    {
        $never = $this->gatewayOrder();
        $this->cancelWithoutRefund($never);
        $started = $this->gatewayOrder();
        $this->cancelProperly($started);
        $done = $this->gatewayOrder();
        $this->cancelProperly($done);
        PaymentRefund::query()->latest('id')->firstOrFail()->update(['status' => 'completed']);

        $this->assertListed([
            [$never->id, 'customer (gcash)', $never->customer_id, '200.00', 'never refunded', 'not recorded', ''],
            [$started->id, 'customer (gcash)', $started->customer_id, '200.00', 'refund processing', 'not recorded', 'check the payment gateway'],
        ]);
    }

    public function test_cases_that_need_a_check_before_paying_are_marked(): void
    {
        $paidOut = $this->walletOrder();
        WalletService::credit(User::factory()->create(), 90, "Store earnings for order #{$paidOut->id}", Order::class, $paidOut->id);
        $this->cancelWithoutRefund($paidOut);
        $byHand = $this->walletOrder();
        $this->cancelWithoutRefund($byHand);
        $this->travel(5)->minutes();
        WalletService::credit($byHand->customer, 137.5, 'Manual refund', 'admin_adjustment', 1);

        $this->assertListed([
            [$paidOut->id, 'customer (LesPay wallet)', $paidOut->customer_id, '137.50', 'never refunded', 'not recorded', 'store or rider was already paid'],
            [$byHand->id, 'customer (LesPay wallet)', $byHand->customer_id, '137.50', 'never refunded', 'not recorded', 'maybe refunded by hand'],
        ]);
    }

    public function test_refunded_unpaid_and_finished_orders_are_not_listed(): void
    {
        $this->cancelProperly($this->walletOrder());
        $this->cancelWithoutRefund($this->order());
        $this->walletOrder()->update(['status' => 'completed']);

        $this->assertListed([]);
        $this->artisan('orders:unrefunded')->expectsOutputToContain('No unrefunded cancelled orders found.')->assertSuccessful();
    }

    public function test_the_table_shows_the_total_and_changes_nothing(): void
    {
        $order = $this->walletOrder();
        $this->hold($order, 20);
        $this->cancelWithoutRefund($order);
        $before = $this->moneyTables();

        $this->artisan('orders:unrefunded')->expectsOutputToContain('2 unreturned amounts, PHP 157.50 in total.')->assertSuccessful();

        $this->assertEquals($before, $this->moneyTables());
    }

    private function assertListed(array $expected): void
    {
        $this->assertSame(0, Artisan::call('orders:unrefunded', ['--json' => true]));
        $rows = json_decode(Artisan::output(), true, flags: JSON_THROW_ON_ERROR);

        $this->assertSame($expected, array_map(fn (array $row) => [
            $row['order_id'], $row['owed_to'], $row['user_id'], $row['amount'], $row['refund_state'], $row['cancelled_by'], $row['check_first'],
        ], $rows));
        foreach ($rows as $row) {
            $this->assertMatchesRegularExpression('/^\d{4}-\d\d-\d\d$/', $row['cancelled_on']);
        }
    }

    private function moneyTables(): array
    {
        return array_map(fn (string $table) => DB::table($table)->orderBy('id')->get()->all(), ['orders', 'payments', 'payment_refunds', 'wallets', 'wallet_transactions']);
    }

    private function order(string $method = 'cash', string $paymentStatus = 'pending'): Order
    {
        return Order::factory()->create([
            'payment_method' => $method, 'payment_status' => $paymentStatus, 'status' => 'accepted',
            'estimated_fare' => 137.5, 'actual_fare' => null, 'discount_amount' => 0,
        ]);
    }

    private function walletOrder(): Order
    {
        $order = $this->order('wallet');
        WalletService::credit($order->customer, 1000, 'Top up');
        OrderWalletPaymentService::payWithWallet($order);

        return $order->fresh();
    }

    private function gatewayOrder(): Order
    {
        $order = $this->order('gcash', 'paid');
        Payment::create([
            'order_id' => $order->id, 'customer_id' => $order->customer_id, 'amount' => 200, 'currency' => 'PHP',
            'method' => 'gcash', 'status' => 'paid', 'provider' => 'paymongo', 'provider_reference' => 'pay_'.$order->id,
        ]);

        return $order;
    }

    private function hold(Order $order, float $amount): User
    {
        $rider = User::factory()->create();
        WalletService::credit($rider, 500, 'Top up');
        WalletService::debit($rider, $amount, "Shipping fee hold for order #{$order->id}", Order::class, $order->id);

        return $rider;
    }

    private function cancelProperly(Order $order): void
    {
        OrderCancellationService::process($order);
        $order->status = 'cancelled';
        $order->cancelled_at = now();
        $order->save();
    }

    /** What the admin panel did before it went through the API. */
    private function cancelWithoutRefund(Order $order, ?User $admin = null): void
    {
        DB::table('orders')->where('id', $order->id)->update(['status' => 'cancelled', 'cancelled_at' => now()]);

        if ($admin) {
            DB::table('order_tracking_events')->insert([
                'order_id' => $order->id, 'user_id' => $admin->id, 'event_type' => 'order_status_changed',
                'event_title' => 'Status changed to cancelled', 'event_description' => 'Admin changed the order status.',
                'event_category' => 'order', 'metadata' => json_encode(['from' => 'accepted', 'to' => 'cancelled']),
                'is_visible_to_customer' => true, 'is_milestone' => true, 'event_time' => now(),
                'created_at' => now(), 'updated_at' => now(),
            ]);
        }
    }
}
