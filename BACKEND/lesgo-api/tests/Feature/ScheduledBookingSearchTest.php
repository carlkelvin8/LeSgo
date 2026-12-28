<?php

namespace Tests\Feature;

use App\Jobs\AutoCancelStaleOrdersJob;
use App\Jobs\NotifyNearbyDriversNewOrderJob;
use App\Jobs\ProcessCancelledGatewayRefundJob;
use App\Jobs\ProcessPaymentWebhookJob;
use App\Models\Order;
use App\Models\Payment;
use App\Models\Service;
use App\Models\User;
use App\Services\OrderWalletPaymentService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Queue;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/**
 * Riders get 30 minutes to take a booking from the moment they can first see
 * it, however long before that the customer placed it.
 */
class ScheduledBookingSearchTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        config(['scheduler.backlog_max_age_hours' => 24]);
        $this->freezeSecond();
    }

    public static function scheduleColumns(): array
    {
        return ['scheduled_at' => ['scheduled_at'], 'scheduled_delivery_time' => ['scheduled_delivery_time']];
    }

    #[DataProvider('scheduleColumns')]
    public function test_a_due_booking_gets_the_full_search_before_it_is_cancelled(string $column): void
    {
        $order = $this->booking(['created_at' => now()->subHours(3), $column => now()->subMinute()]);

        $this->artisan('orders:process-scheduled')->assertSuccessful();

        $this->assertSearchedForThirtyMinutes($order);
    }

    public function test_a_booking_released_late_still_gets_the_full_search(): void
    {
        // The scheduler was down when the booking came due.
        $order = $this->booking(['created_at' => now()->subHours(5), 'scheduled_at' => now()->subHours(2)]);

        $this->artisan('orders:process-scheduled')->assertSuccessful();

        $this->assertSearchedForThirtyMinutes($order);
    }

    #[DataProvider('scheduleColumns')]
    public function test_a_booking_that_waited_as_pending_gets_the_full_search(string $column): void
    {
        // Never "scheduled", so no command releases it: it opens to riders when it comes due.
        $order = $this->booking(['status' => 'pending', 'created_at' => now()->subHours(3), $column => now()]);

        $this->assertSearchedForThirtyMinutes($order);
    }

    public function test_a_booking_with_two_times_is_released_when_riders_can_take_it(): void
    {
        $order = $this->booking([
            'created_at' => now()->subHours(3),
            'scheduled_delivery_time' => now()->subMinute(),
            'scheduled_at' => now()->addHour(),
        ]);

        $this->artisan('orders:process-scheduled')->assertSuccessful();
        $this->assertSame('scheduled', $order->fresh()->status);

        $this->travel(60)->minutes();
        $this->artisan('orders:process-scheduled')->assertSuccessful();

        Queue::assertPushed(NotifyNearbyDriversNewOrderJob::class, 1);
        $this->assertSearchedForThirtyMinutes($order);
    }

    // ── Booked more than a day ahead ─────────────────────────────────────────

    public function test_a_wallet_booking_made_days_ahead_is_refunded_when_nobody_takes_it(): void
    {
        $customer = User::factory()->create(['role' => 'customer']);
        $wallet = $customer->wallet()->create(['balance' => 1000, 'currency' => 'PHP']);
        $order = $this->booking([
            'customer_id' => $customer->id,
            'created_at' => now()->subDays(3),
            'scheduled_delivery_time' => now()->subMinute(),
            'payment_method' => 'wallet',
        ]);
        OrderWalletPaymentService::payWithWallet($order);
        $this->assertSame(835.0, (float) $wallet->fresh()->balance);

        $this->artisan('orders:process-scheduled')->assertSuccessful();

        $this->assertSearchedForThirtyMinutes($order);
        $this->assertSame('refunded', $order->fresh()->payment_status);
        $this->assertSame(1000.0, (float) $wallet->fresh()->balance);

        (new AutoCancelStaleOrdersJob)->handle();
        $this->assertSame(1000.0, (float) $wallet->fresh()->balance, 'refunded once');
    }

    public function test_an_online_booking_made_days_ahead_is_refunded_when_nobody_takes_it(): void
    {
        $order = $this->booking([
            'created_at' => now()->subDays(3),
            'scheduled_at' => now()->subMinute(),
            'payment_method' => 'gcash',
            'payment_status' => 'paid',
        ]);
        $payment = $this->gatewayPayment($order, 'paid');

        $this->artisan('orders:process-scheduled')->assertSuccessful();

        $this->assertSearchedForThirtyMinutes($order);
        $this->assertDatabaseHas('payment_refunds', ['payment_id' => $payment->id, 'amount' => 165]);
        Queue::assertPushed(ProcessCancelledGatewayRefundJob::class, 1);
    }

    public function test_a_booking_made_in_the_app_two_days_ahead_gets_the_full_search(): void
    {
        $this->actingAsRole('customer');
        $id = $this->postJson('/api/v1/orders', [
            'service_id' => Service::factory()->create(['code' => 'LESGO'])->id,
            'pickup' => ['address' => '123 Rizal St', 'lat' => 14.5995, 'lng' => 120.9842],
            'dropoff' => ['address' => '456 Mabini Ave', 'lat' => 14.6090, 'lng' => 121.0000],
            'estimated_distance_m' => 5000,
            'payment_method' => 'cash',
            'scheduled_delivery_time' => now()->addDays(2)->toISOString(),
        ])->assertCreated()->assertJsonPath('data.status', 'scheduled')->json('data.id');

        $this->travel(2)->days();
        $this->artisan('orders:process-scheduled')->assertSuccessful();

        Queue::assertPushed(NotifyNearbyDriversNewOrderJob::class, 1);
        $this->assertSearchedForThirtyMinutes(Order::findOrFail($id));
    }

    public function test_a_booking_due_before_the_catch_up_window_is_left_for_review(): void
    {
        $order = $this->booking(['status' => 'pending', 'created_at' => now()->subDays(5), 'scheduled_at' => now()->subDays(3)]);

        (new AutoCancelStaleOrdersJob)->handle();

        $this->assertSame('pending', $order->fresh()->status);
    }

    public function test_the_backlog_report_counts_what_the_job_will_cancel(): void
    {
        $this->booking(['status' => 'pending', 'created_at' => now()->subDays(3), 'scheduled_at' => now()->subHour()]);
        $this->booking(['status' => 'pending', 'created_at' => now()->subDays(5), 'scheduled_at' => now()->subDays(3)]);
        $this->booking(['status' => 'pending', 'created_at' => now()->subHours(3), 'scheduled_at' => now()->subMinute()]);

        Artisan::call('lesgo:scheduler-backlog');

        $this->assertMatchesRegularExpression('/AutoCancelStaleOrdersJob[^\n]*\|\s*1\s*\|\s*1 \(0 paid online\)/', Artisan::output());
    }

    // ── Paid online: riders see the booking only once the payment arrives ────

    public function test_a_payment_that_arrives_late_starts_the_search(): void
    {
        $order = $this->booking([
            'status' => 'pending',
            'created_at' => now()->subMinutes(29),
            'payment_method' => 'gcash',
        ]);
        $this->gatewayPayment($order, 'pending');

        (new ProcessPaymentWebhookJob('xendit', [
            'id' => "inv_{$order->id}", 'status' => 'PAID', 'amount' => 165, 'currency' => 'PHP',
        ]))->handle();

        Queue::assertPushed(NotifyNearbyDriversNewOrderJob::class, 1);
        $this->assertSearchedForThirtyMinutes($order);
    }

    public function test_an_unpaid_online_booking_is_closed_when_due_and_never_offered(): void
    {
        $order = $this->booking([
            'created_at' => now()->subDays(3),
            'scheduled_at' => now()->subMinute(),
            'payment_method' => 'gcash',
        ]);
        $payment = $this->gatewayPayment($order, 'pending');

        (new AutoCancelStaleOrdersJob)->handle();
        $this->assertSame('scheduled', $order->fresh()->status);

        $this->artisan('orders:process-scheduled')->assertSuccessful();
        (new AutoCancelStaleOrdersJob)->handle();

        $this->assertSame('cancelled', $order->fresh()->status);
        $this->assertStringContainsString('payment was not completed', $order->fresh()->cancel_reason);
        $this->assertSame('failed', $payment->fresh()->status);
        $this->assertDatabaseCount('payment_refunds', 0);
        Queue::assertNotPushed(NotifyNearbyDriversNewOrderJob::class);
    }

    /** Call this at the moment riders can first take the booking. */
    private function assertSearchedForThirtyMinutes(Order $order): void
    {
        foreach ([0, 29] as $minutes) {
            $this->travel($minutes)->minutes();
            (new AutoCancelStaleOrdersJob)->handle();
            $this->assertSame('pending', $order->fresh()->status, "cancelled {$minutes} minutes into the search");
        }

        $this->travel(2)->minutes();
        (new AutoCancelStaleOrdersJob)->handle();
        $this->assertSame('cancelled', $order->fresh()->status, 'still open after the search ended');
        $this->assertStringContainsString('no driver found within 30 minutes', $order->fresh()->cancel_reason);
    }

    private function booking(array $attributes): Order
    {
        return Order::factory()->create($attributes + ['status' => 'scheduled', 'estimated_fare' => 165]);
    }

    private function gatewayPayment(Order $order, string $status): Payment
    {
        return Payment::create([
            'order_id' => $order->id,
            'customer_id' => $order->customer_id,
            'amount' => 165,
            'currency' => 'PHP',
            'method' => 'gcash',
            'status' => $status,
            'provider' => 'xendit',
            'provider_reference' => "inv_{$order->id}",
        ]);
    }
}
