<?php

namespace Tests\Feature;

use App\Jobs\AutoCancelStaleOrdersJob;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\RegistrationFeePayment;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Queue;
use Tests\TestCase;

/**
 * Turning on a scheduler that has not been running must not make jobs act on their whole backlog.
 * Inside the catch-up window behaviour is unchanged; older records are left for a human decision.
 */
class SchedulerCatchUpProtectionTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        config(['scheduler.backlog_max_age_hours' => 24]);
    }

    private function order(array $attrs, string $createdAgo = '-1 hour'): Order
    {
        $customer = User::factory()->create(['role' => 'customer']);
        Wallet::updateOrCreate(['user_id' => $customer->id], ['balance' => 0, 'currency' => 'PHP']);
        $order = Order::factory()->create(array_merge([
            'customer_id' => $customer->id,
            'service_id' => Service::factory()->create(['code' => 'LESGO'])->id,
            'payment_method' => 'cash',
            'payment_status' => 'pending',
            'estimated_fare' => 100,
        ], $attrs));
        $order->forceFill(['created_at' => now()->modify($createdAgo)])->saveQuietly();

        return $order->fresh();
    }

    private function merchantFeeLapsed(string $ago): RegistrationFeePayment
    {
        $user = User::factory()->create(['role' => 'partner_admin']);

        return RegistrationFeePayment::create([
            'user_id' => $user->id,
            'account_type' => RegistrationFeePayment::TYPE_MERCHANT,
            'amount' => RegistrationFeePayment::PARTNER_ANNUAL_FEE,
            'currency' => 'PHP',
            'payment_status' => RegistrationFeePayment::PAYMENT_PAID,
            'payment_date' => now()->subYear()->modify($ago),
            'application_status' => RegistrationFeePayment::APP_APPROVED,
            'is_grandfathered' => false,
            'paymongo_reference' => 'reg-fee-test-'.$user->id,
            'idempotency_key' => 'reg-fee-test-'.$user->id,
        ]);
    }

    public function test_auto_cancel_only_touches_orders_inside_the_window(): void
    {
        $recent = $this->order(['status' => 'pending'], '-2 hours');
        $backlog = $this->order(['status' => 'pending'], '-3 days');

        (new AutoCancelStaleOrdersJob)->handle();

        $this->assertSame('cancelled', $recent->fresh()->status, 'normal behaviour unchanged');
        $this->assertSame('pending', $backlog->fresh()->status, 'backlog is left for review (no automatic refund)');
    }

    public function test_scheduled_order_dispatch_skips_orders_due_long_ago(): void
    {
        $recent = $this->order(['status' => 'scheduled', 'scheduled_at' => now()->subMinutes(5)]);
        $backlog = $this->order(['status' => 'scheduled', 'scheduled_at' => now()->subDays(3)]);

        $this->artisan('orders:process-scheduled')->assertSuccessful();

        $this->assertNotSame('scheduled', $recent->fresh()->status, 'a just-due order is dispatched as before');
        $this->assertSame('scheduled', $backlog->fresh()->status, 'a 3-day-old scheduled order is not sent to riders');
    }

    public function test_stale_reassignment_skips_orders_stuck_for_longer_than_the_window(): void
    {
        $rider = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create(['user_id' => $rider->id, 'status' => 'active']);
        $recent = $this->order(['status' => 'accepted', 'driver_id' => $profile->id, 'accepted_at' => now()->subMinutes(30)]);
        $backlog = $this->order(['status' => 'accepted', 'driver_id' => $profile->id, 'accepted_at' => now()->subDays(3)]);

        $this->artisan('orders:reassign-stale --timeout=10')->assertSuccessful();

        $this->assertNotSame('accepted', $recent->fresh()->status, 'recently stale order is reassigned as before');
        $this->assertSame('accepted', $backlog->fresh()->status);
        $this->assertSame($profile->id, $backlog->fresh()->driver_id);
    }

    public function test_lapsed_renewals_are_not_held_back_because_request_time_already_blocks_the_merchant(): void
    {
        $backlog = $this->merchantFeeLapsed('-40 days');

        // Enforcement does not depend on the job: an expired year already fails the live check.
        $this->assertFalse($backlog->fresh()->isFeeSatisfied());
        $this->assertFalse($backlog->fresh()->shouldBeActive());

        // The job aligns stored state (store hidden, renewal payment opened) even for old lapses, so a
        // store can never stay visible to customers while its merchant is blocked.
        $this->artisan('registration-fees:renew-partners')->assertSuccessful();
        $this->assertSame(RegistrationFeePayment::PAYMENT_UNPAID, $backlog->fresh()->payment_status);
    }

    public function test_backlog_report_is_read_only_and_counts_held_back_records(): void
    {
        $this->order(['status' => 'pending'], '-3 days');
        $this->merchantFeeLapsed('-40 days');

        $before = [Order::count(), DB::table('registration_fee_payments')->where('payment_status', 'paid')->count()];
        DB::connection()->enableQueryLog();

        $this->artisan('lesgo:scheduler-backlog')->assertSuccessful();

        $writes = collect(DB::connection()->getQueryLog())
            ->pluck('query')
            ->filter(fn ($sql) => preg_match('/^\s*(insert|update|delete|alter|drop|truncate)\b/i', $sql));
        $this->assertCount(0, $writes, 'the report must never write');
        $this->assertSame($before, [Order::count(), DB::table('registration_fee_payments')->where('payment_status', 'paid')->count()]);
    }
}
