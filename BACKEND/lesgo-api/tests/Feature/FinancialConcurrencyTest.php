<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\LesbuyItem;
use App\Models\Order;
use App\Models\Partner;
use App\Models\PaymentWebhookEvent;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use App\Models\WalletTopUp;
use App\Models\WalletTransaction;
use Illuminate\Foundation\Testing\DatabaseMigrations;
use PHPUnit\Framework\Attributes\Group;
use Tests\TestCase;

/**
 * REAL concurrency tests for money paths: several OS processes hit the same rows at the same
 * instant (scripts/concurrency/financial-race-worker.php).
 *
 * Row locks and unique-index races only behave like production on a lock-capable database, so the
 * class is skipped on SQLite. Run against PostgreSQL (production engine):
 *
 *   DB_CONNECTION=pgsql DB_HOST=127.0.0.1 DB_DATABASE=lesgo_test DB_USERNAME=... \
 *     php artisan test --filter FinancialConcurrencyTest
 */
#[Group('concurrency')]
class FinancialConcurrencyTest extends TestCase
{
    use DatabaseMigrations;

    private const WORKERS = 6;

    protected function setUp(): void
    {
        $driver = getenv('DB_CONNECTION') ?: 'sqlite';
        if (! in_array($driver, ['pgsql', 'mysql', 'mariadb'], true)) {
            $this->markTestSkipped('Needs a lock-capable database (set DB_CONNECTION=pgsql). SQLite serializes writers.');
        }

        parent::setUp();
    }

    /**
     * Start all workers, release them at the same instant, and return each worker's output line.
     *
     * @param  list<list<string>>  $argSets
     * @return list<string>
     */
    private function race(array $argSets): array
    {
        $startAt = microtime(true) + 3.0; // workers need time to boot before the shared start line
        $script = base_path('scripts/concurrency/financial-race-worker.php');
        $procs = [];
        foreach ($argSets as $args) {
            $proc = proc_open(
                array_merge([PHP_BINARY, '-d', 'extension=sodium', $script, (string) $startAt], $args),
                [1 => ['pipe', 'w'], 2 => ['pipe', 'w']],
                $pipes
            );
            $this->assertIsResource($proc, 'could not start worker');
            $procs[] = [$proc, $pipes];
        }

        $out = [];
        foreach ($procs as $i => [$proc, $pipes]) {
            $line = trim((string) stream_get_contents($pipes[1]));
            $err = stream_get_contents($pipes[2]);
            fclose($pipes[1]);
            fclose($pipes[2]);
            proc_close($proc);
            $this->assertNotSame('', $line, "worker {$i} produced no output: {$err}");
            $out[] = $line;
        }

        return $out;
    }

    private function walletUser(float $balance, string $role = 'driver'): User
    {
        $user = User::factory()->create(['role' => $role]);
        Wallet::updateOrCreate(['user_id' => $user->id], ['balance' => $balance, 'currency' => 'PHP']);

        return $user;
    }

    private function balance(User $user): float
    {
        return (float) Wallet::where('user_id', $user->id)->value('balance');
    }

    public function test_concurrent_full_balance_withdrawals_cannot_overdraw(): void
    {
        $user = $this->walletUser(100.00);

        $out = $this->race(array_fill(0, self::WORKERS, ['debit', (string) $user->id, '100']));

        $this->assertSame(1, count(array_filter($out, fn ($o) => $o === 'ok')), 'exactly one debit may succeed: '.json_encode($out));
        $this->assertEqualsWithDelta(0.0, $this->balance($user), 0.001);
        $this->assertSame(1, WalletTransaction::where('type', 'debit')->count());
    }

    public function test_concurrent_partial_debits_never_go_negative_and_ledger_matches_balance(): void
    {
        $user = $this->walletUser(100.00);

        $out = $this->race(array_fill(0, self::WORKERS, ['debit', (string) $user->id, '30']));

        $ok = count(array_filter($out, fn ($o) => $o === 'ok'));
        $this->assertSame(3, $ok, '3 x 30 fit in 100, the rest must be refused: '.json_encode($out));
        $this->assertEqualsWithDelta(10.0, $this->balance($user), 0.001);

        // Every ledger row must chain: balance_after == balance_before - amount, no lost updates.
        $rows = WalletTransaction::where('type', 'debit')->orderBy('id')->get();
        $this->assertCount(3, $rows);
        foreach ($rows as $row) {
            $this->assertEqualsWithDelta((float) $row->balance_before - (float) $row->amount, (float) $row->balance_after, 0.001);
        }
        $this->assertEqualsWithDelta(10.0, (float) $rows->last()->balance_after, 0.001);
    }

    public function test_concurrent_settlement_of_one_order_credits_store_and_rider_exactly_once(): void
    {
        $owner = $this->walletUser(0.0, 'partner_admin');
        $partner = Partner::factory()->create(['user_id' => $owner->id, 'status' => 'active']);
        $riderUser = $this->walletUser(0.0);
        $profile = DriverProfile::factory()->create(['user_id' => $riderUser->id, 'status' => 'active']);
        $customer = $this->walletUser(0.0, 'customer');

        $order = Order::factory()->create([
            'customer_id' => $customer->id,
            'partner_id' => $partner->id,
            'driver_id' => $profile->id,
            'service_id' => Service::factory()->create(['code' => 'LESEAT'])->id,
            'status' => 'completed',
            'payment_method' => 'gcash',
            'payment_status' => 'paid',
            'estimated_fare' => 100,
            'actual_fare' => 100,
            'meta' => [],
        ]);
        LesbuyItem::create(['order_id' => $order->id, 'name' => 'Burger', 'quantity' => 2, 'estimated_price' => 75]);

        // The worker deliberately does not persist the "settled" meta flags, so every worker passes
        // the application-level check and only the database unique key can stop duplicates.
        $out = $this->race(array_fill(0, self::WORKERS, ['settle', (string) $order->id]));

        $this->assertNotContains('refused', array_map(fn ($o) => explode(':', $o)[0], $out), json_encode($out));
        $this->assertEqualsWithDelta(150.0, $this->balance($owner), 0.001, 'store credited once');
        $this->assertEqualsWithDelta(100.0, $this->balance($riderUser), 0.001, 'rider credited once');
        $this->assertSame(2, WalletTransaction::where('type', 'credit')
            ->where('source_type', Order::class)->where('source_id', $order->id)->count());
    }

    /** Two workers lock the same two wallets in opposite orders: a guaranteed deadlock. */
    private function opposingLockRace(int $attempts): array
    {
        $a = Wallet::where('user_id', $this->walletUser(0.0)->id)->value('id');
        $b = Wallet::where('user_id', $this->walletUser(0.0)->id)->value('id');

        return [$a, $b, $this->race([
            ['deadlock', (string) $a, (string) $b, (string) $attempts],
            ['deadlock', (string) $b, (string) $a, (string) $attempts],
        ])];
    }

    public function test_postgres_detects_the_deadlock_and_without_retry_exactly_one_side_fails(): void
    {
        [$a, $b, $out] = $this->opposingLockRace(attempts: 1);

        sort($out);
        $this->assertSame('ok:tries=1', $out[0], json_encode($out));
        $this->assertStringStartsWith('refused:', $out[1], 'one transaction must be chosen as the deadlock victim');

        // The victim was fully rolled back: only the survivor's two increments landed.
        $this->assertEqualsWithDelta(1.0, (float) Wallet::find($a)->balance, 0.001);
        $this->assertEqualsWithDelta(1.0, (float) Wallet::find($b)->balance, 0.001);
    }

    public function test_top_level_transaction_retry_recovers_from_a_real_deadlock(): void
    {
        // Same retry count WalletService uses for credit/debit/top-up (DEADLOCK_RETRIES).
        $retries = (new \ReflectionClassConstant(\App\Services\WalletService::class, 'DEADLOCK_RETRIES'))->getValue();
        [$a, $b, $out] = $this->opposingLockRace(attempts: $retries);

        sort($out);
        $this->assertSame('ok:tries=1', $out[0], json_encode($out));
        $this->assertMatchesRegularExpression('/^ok:tries=[2-9]$/', $out[1], 'the deadlock victim must be retried and succeed');

        // Both transactions committed exactly once: no lost or doubled increments after the retry.
        $this->assertEqualsWithDelta(2.0, (float) Wallet::find($a)->balance, 0.001);
        $this->assertEqualsWithDelta(2.0, (float) Wallet::find($b)->balance, 0.001);
    }

    public function test_concurrent_duplicate_webhook_deliveries_credit_the_wallet_once(): void
    {
        $user = $this->walletUser(0.0, 'customer');
        $wallet = Wallet::where('user_id', $user->id)->firstOrFail();
        WalletTopUp::create([
            'user_id' => $user->id, 'wallet_id' => $wallet->id, 'amount' => 200.00, 'fee' => 6.00,
            'total_charged' => 206.00, 'currency' => 'PHP', 'status' => 'pending', 'payment_method' => 'gcash',
            'provider' => 'xendit', 'gateway_reference' => 'inv_race_1', 'external_id' => 'lespay-inv_race_1',
        ]);

        $payload = base64_encode(json_encode(['id' => 'inv_race_1', 'status' => 'PAID']));
        $out = $this->race(array_fill(0, self::WORKERS, ['webhook', 'race-token', $payload]));

        // Every delivery is acknowledged (the gateway must not see errors and retry forever)...
        $this->assertSame(array_fill(0, self::WORKERS, '200'), $out, json_encode($out));
        // ...but the event is stored once and the money moves once.
        $this->assertSame(1, PaymentWebhookEvent::count());
        $this->assertEqualsWithDelta(200.0, $this->balance($user), 0.001);
        $this->assertSame(1, WalletTransaction::where('wallet_id', $wallet->id)->where('type', 'credit')->count());
    }
}
