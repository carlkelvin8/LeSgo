<?php

namespace Tests\Feature;

use App\Models\Order;
use App\Models\User;
use App\Models\Wallet;
use App\Models\WalletTransaction;
use App\Services\OrderSettlementService;
use App\Services\WalletService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use ReflectionMethod;
use Tests\TestCase;

class SettlementIdempotencyTest extends TestCase
{
    use RefreshDatabase;

    /**
     * Simulates the race the application-level "already credited?" check cannot close:
     * another request committed the same logical credit (same idempotency key) between this
     * request's check and its insert. The database must reject the duplicate, the caller must
     * swallow it, and the balance must not change.
     */
    public function test_concurrent_duplicate_settlement_credit_is_blocked_by_the_database_and_swallowed(): void
    {
        $user = User::factory()->create(['role' => 'driver']);
        $wallet = Wallet::factory()->create(['user_id' => $user->id, 'balance' => 0]);

        $order = new Order();
        $order->id = 987654;
        $description = 'Delivery fare for order #987654';
        $key = 'order-credit:987654:'.$wallet->id.':'.sha1($description);

        // The "other request" already committed this credit (with a different description, so the
        // application-level lookup does not see it).
        WalletService::credit($user, 70.00, 'committed by a concurrent request', Order::class, 987654, $key);
        $this->assertEquals(70.00, (float) $wallet->fresh()->balance);

        $creditOnce = new ReflectionMethod(OrderSettlementService::class, 'creditOnce');
        $creditOnce->setAccessible(true);
        $creditOnce->invoke(null, $user, 70.00, $description, $order);

        $this->assertEquals(70.00, (float) $wallet->fresh()->balance, 'duplicate must not credit again');
        $this->assertSame(1, WalletTransaction::where('wallet_id', $wallet->id)->count());
    }

    public function test_sequential_replays_credit_exactly_once(): void
    {
        $user = User::factory()->create(['role' => 'driver']);
        $wallet = Wallet::factory()->create(['user_id' => $user->id, 'balance' => 0]);
        $order = new Order();
        $order->id = 555;

        $creditOnce = new ReflectionMethod(OrderSettlementService::class, 'creditOnce');
        $creditOnce->setAccessible(true);
        $creditOnce->invoke(null, $user, 40.00, 'Delivery fare for order #555', $order);
        $creditOnce->invoke(null, $user, 40.00, 'Delivery fare for order #555', $order);

        $this->assertEquals(40.00, (float) $wallet->fresh()->balance);
    }
}
