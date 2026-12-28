<?php

namespace Tests\Feature;

use App\Events\OrderStatusUpdated;
use App\Jobs\AutoCancelStaleOrdersJob;
use App\Jobs\ProcessCancelledGatewayRefundJob;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\OrderTrackingEvent;
use App\Models\Partner;
use App\Models\Payment;
use App\Models\PaymentRefund;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use App\Services\OrderCancellationService;
use App\Services\OrderDriverWalletService;
use App\Services\RegistrationFeeService;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Queue;
use Illuminate\Testing\TestResponse;
use Tests\TestCase;

/** What an admin may do to an order's status, and what it does to everyone's money. */
class AdminOrderStatusTest extends TestCase
{
    private const FARE = 100.0;

    private const HOLD = 30.0; // Basic package: LeSgo keeps 30% of the fare.

    private const PAID = 137.5;

    private User $admin;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        $this->admin = User::factory()->create(['role' => 'admin']);
    }

    public function test_cancelling_refunds_the_recorded_amounts_exactly_once(): void
    {
        $order = $this->heldOrder(['payment_method' => 'wallet', 'payment_status' => 'paid']);
        $this->payment($order, 'wallet');
        // The fare changed after payment: the refund must follow what was charged.
        $order->update(['estimated_fare' => 999]);

        $this->setStatus($order, 'cancelled')->assertOk();
        $this->setStatus($order, 'cancelled')->assertOk();

        $this->assertSame(self::PAID, $this->balance($order->customer));
        $this->assertSame(500.0, $this->balance($order->driverProfile->user));
        $this->assertSame('refunded', $order->fresh()->payment_status);
    }

    public function test_cancelling_starts_one_gateway_refund(): void
    {
        $order = $this->heldOrder(['payment_method' => 'gcash', 'payment_status' => 'paid']);
        $this->payment($order, 'gcash');

        $this->setStatus($order, 'cancelled')->assertOk();
        $this->setStatus($order, 'cancelled')->assertOk();

        $this->assertSame([self::PAID], PaymentRefund::pluck('amount')->map(fn ($amount) => (float) $amount)->all());
        Queue::assertPushed(ProcessCancelledGatewayRefundJob::class, 1);
    }

    public function test_a_repeated_cancel_keeps_the_first_reason_and_time(): void
    {
        $order = $this->heldOrder();
        $this->setStatus($order, 'cancelled', 'Store closed')->assertOk();
        $cancelledAt = $order->fresh()->cancelled_at;

        $this->travel(5)->minutes();
        $this->setStatus($order, 'cancelled', 'Pressed twice')->assertOk();

        $this->assertSame('Store closed', $order->fresh()->cancel_reason);
        $this->assertEquals($cancelledAt, $order->fresh()->cancelled_at);
        $this->assertSame(1, OrderTrackingEvent::where('order_id', $order->id)->count());
    }

    public function test_the_payment_status_of_a_cancelled_order_can_still_be_corrected(): void
    {
        $order = $this->heldOrder();
        $this->setStatus($order, 'cancelled')->assertOk();

        $this->actingAs($this->admin, 'sanctum')->patchJson("/api/v1/orders/{$order->id}/status", [
            'status' => 'cancelled', 'payment_status' => 'refunded',
        ])->assertOk();

        $this->assertSame('refunded', $order->fresh()->payment_status);
        $this->assertSame(500.0, $this->balance($order->driverProfile->user));
    }

    public function test_a_paid_out_order_cannot_be_cancelled_even_after_it_is_reopened(): void
    {
        $order = $this->paidOutOrder();

        $this->setStatus($order, 'cancelled')->assertConflict();
        $this->setStatus($order, 'picked_up')->assertOk();
        $this->setStatus($order, 'cancelled')->assertConflict();

        $this->assertSame('picked_up', $order->fresh()->status);
        $this->assertSame(0.0, $this->balance($order->customer));
        $this->assertSame(500.0 - self::HOLD + self::FARE, $this->balance($order->driverProfile->user));
    }

    public function test_nobody_can_cancel_a_reopened_order_that_was_paid_out(): void
    {
        $order = $this->paidOutOrder();
        $this->setStatus($order, 'driver_arrived_at_pickup')->assertOk();
        $paid = 500.0 - self::HOLD + self::FARE;

        $this->assertNeitherCustomerNorRiderCanCancel($order);

        $this->assertSame('driver_arrived_at_pickup', $order->fresh()->status);
        $this->assertSame($order->driver_id, $order->fresh()->driver_id);
        $this->assertSame(0.0, $this->balance($order->customer));
        $this->assertSame($paid, $this->balance($order->driverProfile->user));
    }

    public function test_a_reopened_cash_order_does_not_give_the_rider_the_commission_back(): void
    {
        $order = $this->heldOrder(['status' => 'picked_up', 'proof_images' => ['orders/proof.jpg']]);
        $this->setStatus($order, 'completed')->assertOk();
        $this->setStatus($order, 'driver_arrived_at_pickup')->assertOk();

        $this->assertNeitherCustomerNorRiderCanCancel($order);

        $this->assertSame(500.0 - self::HOLD, $this->balance($order->driverProfile->user));
    }

    public function test_a_reopened_order_is_not_taken_from_its_rider_automatically(): void
    {
        $order = $this->paidOutOrder();
        // The state an admin leaves behind when the order is set back to accepted.
        Order::whereKey($order->id)->update(['status' => 'accepted', 'accepted_at' => now()->subHour()]);
        $before = $this->balance($order->driverProfile->user);

        $this->artisan('orders:reassign-stale')->assertSuccessful();

        $this->assertSame($order->driver_id, $order->fresh()->driver_id);
        $this->assertSame($before, $this->balance($order->driverProfile->user));
    }

    public function test_the_automatic_cancellation_leaves_paid_out_orders_alone_and_goes_on(): void
    {
        $paidOut = Order::factory()->create(['status' => 'pending', 'driver_id' => null, 'payment_method' => 'wallet',
            'payment_status' => 'paid', 'meta' => ['merchant_settled' => true], 'completed_at' => now()->subHour(),
            'created_at' => now()->subHour()]);
        $this->payment($paidOut, 'wallet');
        Wallet::updateOrCreate(['user_id' => $paidOut->customer_id], ['balance' => 0]);
        $waiting = Order::factory()->create(['status' => 'pending', 'driver_id' => null, 'payment_method' => 'cash',
            'payment_status' => 'pending', 'created_at' => now()->subHour()]);

        (new AutoCancelStaleOrdersJob)->handle();

        $this->assertSame('pending', $paidOut->fresh()->status);
        $this->assertSame(0.0, $this->balance($paidOut->customer));
        $this->assertSame('cancelled', $waiting->fresh()->status);
    }

    public function test_the_refund_itself_refuses_a_paid_out_order(): void
    {
        $order = $this->paidOutOrder()->fresh();

        try {
            OrderCancellationService::process($order);
            $this->fail('A paid out order was refunded.');
        } catch (\RuntimeException) {
            $this->assertSame(0.0, $this->balance($order->customer));
        }
    }

    public function test_a_cash_order_the_rider_was_paid_for_cannot_be_cancelled(): void
    {
        $order = $this->heldOrder(['status' => 'picked_up', 'proof_images' => ['orders/proof.jpg']]);
        $this->setStatus($order, 'completed')->assertOk();

        $this->setStatus($order, 'cancelled')->assertConflict();

        $this->assertSame('completed', $order->fresh()->status);
        $this->assertSame(500.0 - self::HOLD, $this->balance($order->driverProfile->user));
    }

    public function test_a_cancelled_order_cannot_be_reopened(): void
    {
        $order = $this->heldOrder();
        $this->setStatus($order, 'cancelled')->assertOk();

        foreach (['in_progress', 'picked_up', 'completed', 'pending'] as $status) {
            $this->setStatus($order, $status)->assertConflict();
        }

        $this->assertSame('cancelled', $order->fresh()->status);
    }

    public function test_an_order_a_rider_holds_cannot_go_back_to_waiting(): void
    {
        $order = $this->heldOrder();

        $this->setStatus($order, 'pending')->assertConflict();
        $this->setStatus($order, 'searching_driver')->assertConflict();

        $this->assertSame('accepted', $order->fresh()->status);
    }

    public function test_an_order_without_a_rider_can_go_back_to_pending(): void
    {
        $order = Order::factory()->create(['status' => 'searching_driver']);

        $this->setStatus($order, 'pending')->assertOk();

        $this->assertSame('pending', $order->fresh()->status);
    }

    public function test_the_change_is_recorded_under_the_admins_name_and_announced(): void
    {
        $order = $this->heldOrder();
        Event::fake([OrderStatusUpdated::class]);

        $this->setStatus($order, 'in_progress')->assertOk();

        $event = OrderTrackingEvent::where('order_id', $order->id)->sole();
        $this->assertSame($this->admin->id, $event->user_id);
        $this->assertSame('order_status_changed', $event->event_type);
        $this->assertSame(['from' => 'accepted', 'to' => 'in_progress'], $event->metadata);
        $this->assertTrue($event->is_visible_to_customer);
        $this->assertFalse($event->is_milestone);
        Event::assertDispatchedTimes(OrderStatusUpdated::class, 1);
    }

    public function test_a_refused_change_leaves_no_record(): void
    {
        $order = $this->heldOrder();

        $this->setStatus($order, 'pending')->assertConflict();

        $this->assertSame(0, OrderTrackingEvent::where('order_id', $order->id)->count());
    }

    private function assertNeitherCustomerNorRiderCanCancel(Order $order): void
    {
        $rider = $order->driverProfile->user;
        RegistrationFeeService::ensurePaymentRecord($rider)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);

        foreach ([$order->customer, $rider] as $user) {
            $this->actingAs($user->fresh(), 'sanctum')
                ->patchJson("/api/v1/orders/{$order->id}/status", ['status' => 'cancelled'])
                ->assertConflict();
        }
    }

    private function setStatus(Order $order, string $status, string $reason = 'Admin decision'): TestResponse
    {
        return $this->actingAs($this->admin, 'sanctum')->patchJson("/api/v1/orders/{$order->id}/status", [
            'status' => $status,
            'cancel_reason' => $status === 'cancelled' ? $reason : null,
        ]);
    }

    /** An order whose rider paid the hold with the API's own code. */
    private function heldOrder(array $attributes = []): Order
    {
        $customer = User::factory()->create(['role' => 'customer']);
        Wallet::factory()->create(['user_id' => $customer->id, 'balance' => 0]);
        $rider = DriverProfile::factory()->create();
        Wallet::factory()->create(['user_id' => $rider->user_id, 'balance' => 500]);
        $order = Order::factory()->create($attributes + [
            'customer_id' => $customer->id,
            'driver_id' => $rider->id,
            'status' => 'accepted',
            'estimated_fare' => self::FARE,
        ]);
        OrderDriverWalletService::chargeDriverOnAccept($rider->user, $order);
        $order->save();
        $this->assertSame(500.0 - self::HOLD, $this->balance($rider->user));

        return $order;
    }

    private function paidOutOrder(): Order
    {
        $partner = Partner::factory()->create();
        $order = $this->heldOrder([
            'partner_id' => $partner->id,
            'service_id' => Service::factory()->create(['code' => 'LESEAT'])->id,
            'status' => 'picked_up',
            'payment_method' => 'wallet',
            'payment_status' => 'paid',
            'proof_images' => ['orders/proof.jpg'],
        ]);
        $order->lesbuyItems()->create(['name' => 'Meal', 'quantity' => 1, 'estimated_price' => 60]);
        $this->payment($order, 'wallet');
        $this->setStatus($order, 'completed')->assertOk();
        $this->assertSame(60.0, $this->balance($partner->user));

        return $order;
    }

    private function payment(Order $order, string $method): Payment
    {
        return Payment::create([
            'order_id' => $order->id,
            'customer_id' => $order->customer_id,
            'amount' => self::PAID,
            'currency' => 'PHP',
            'method' => $method,
            'status' => 'paid',
            'provider' => $method === 'wallet' ? 'wallet' : 'paymongo',
            'provider_reference' => 'pay_test_'.$order->id,
        ]);
    }

    private function balance(User $user): float
    {
        return (float) Wallet::where('user_id', $user->id)->value('balance');
    }
}
