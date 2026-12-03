<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use App\Services\RegistrationFeeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Queue;
use Tests\TestCase;

/**
 * Many riders racing for one booking: exactly one may win, the rest are told it is taken,
 * and only the winner is charged / recorded on the order.
 *
 * NOTE: this suite runs on in-memory SQLite, which serializes requests, so it proves the
 * *decision logic* (state check + conflict response + single charge). Row-level lock behaviour
 * (`lockForUpdate`) only exists on PostgreSQL (production); the real parallel stress run is
 * `scripts/concurrency/accept-race.php` (documented in docs/performance-and-concurrency.md).
 */
class OrderAcceptanceContentionTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
    }

    /** @return array{0: User, 1: DriverProfile} */
    private function rider(): array
    {
        $user = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create([
            'user_id' => $user->id,
            'status' => 'active',
            'is_available' => true,
            'package_tier' => 'basic',
        ]);
        RegistrationFeeService::ensurePaymentRecord($user)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);
        Wallet::updateOrCreate(['user_id' => $user->id], ['balance' => 1000.0, 'currency' => 'PHP']);

        return [$user, $profile];
    }

    private function pendingOrder(): Order
    {
        $customer = User::factory()->create(['role' => 'customer']);
        Wallet::updateOrCreate(['user_id' => $customer->id], ['balance' => 0, 'currency' => 'PHP']);

        return Order::factory()->create([
            'customer_id' => $customer->id,
            'service_id' => Service::factory()->create(['code' => 'LESGO'])->id,
            'status' => 'pending',
            'payment_method' => 'cash',
            'payment_status' => 'pending',
            'estimated_fare' => 100,
        ]);
    }

    private function accept(User $rider, Order $order)
    {
        return $this->actingAs($rider, 'sanctum')
            ->patchJson("/api/v1/orders/{$order->id}/status", ['status' => 'accepted']);
    }

    public function test_only_one_of_many_riders_can_accept_the_same_order(): void
    {
        $order = $this->pendingOrder();
        $riders = [];
        for ($i = 0; $i < 8; $i++) {
            $riders[] = $this->rider();
        }

        $outcomes = [];
        foreach ($riders as [$user]) {
            $outcomes[] = $this->accept($user, $order)->getStatusCode();
        }

        $this->assertSame(1, count(array_filter($outcomes, fn ($s) => $s === 200)), 'exactly one rider wins');
        $this->assertSame(7, count(array_filter($outcomes, fn ($s) => in_array($s, [403, 409], true))), 'everyone else is refused');

        $winnerIndex = array_search(200, $outcomes, true);
        $this->assertSame($riders[$winnerIndex][1]->id, $order->fresh()->driver_id);
        $this->assertSame('accepted', $order->fresh()->status);
    }

    public function test_losing_riders_are_not_charged_the_platform_hold(): void
    {
        $order = $this->pendingOrder();
        [$winner] = $this->rider();
        [$loser] = $this->rider();

        $this->accept($winner, $order)->assertOk();
        // Already-taken orders are refused (403 "not available" once accepted; 409 on a true race).
        $this->assertContains($this->accept($loser, $order)->getStatusCode(), [403, 409]);

        $this->assertEquals(1000.0, (float) Wallet::where('user_id', $loser->id)->value('balance'), 'loser keeps full balance');
        $this->assertLessThan(1000.0, (float) Wallet::where('user_id', $winner->id)->value('balance'), 'winner is held the platform cut once');
    }

    public function test_same_rider_retrying_does_not_double_charge(): void
    {
        $order = $this->pendingOrder();
        [$rider] = $this->rider();

        $this->accept($rider, $order)->assertOk();
        $afterFirst = (float) Wallet::where('user_id', $rider->id)->value('balance');

        $this->accept($rider, $order); // retry (network flap) must be safe

        $this->assertEquals($afterFirst, (float) Wallet::where('user_id', $rider->id)->value('balance'));
    }
}
