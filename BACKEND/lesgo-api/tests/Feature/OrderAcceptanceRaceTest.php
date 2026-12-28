<?php

namespace Tests\Feature;

use App\Models\DriverLocation;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use App\Services\RegistrationFeeService;
use Illuminate\Foundation\Testing\DatabaseMigrations;
use PHPUnit\Framework\Attributes\Group;
use Tests\TestCase;

/**
 * REAL concurrency test: several OS processes accept the same order at the same instant.
 *
 * This only means something on a database with row-level locking, so it is skipped unless the
 * suite runs against PostgreSQL (production engine; CI job "test-postgres" does this):
 *
 *   DB_CONNECTION=pgsql DB_HOST=127.0.0.1 DB_DATABASE=lesgo_test DB_USERNAME=... DB_PASSWORD=$PGPASSWORD \
 *     php artisan test --filter OrderAcceptanceRaceTest
 *
 * It is NOT exercised by the default in-memory SQLite run (which serializes requests).
 */
#[Group('concurrency')]
class OrderAcceptanceRaceTest extends TestCase
{
    use DatabaseMigrations;

    private const WORKERS = 6;

    /** One round can miss the overlap by luck; without the rider lock about one in three did. */
    private const ROUNDS = 5;

    protected function setUp(): void
    {
        // Decide BEFORE booting the app: DatabaseMigrations would otherwise run migrate:fresh on the
        // default (in-memory SQLite) connection first.
        $driver = getenv('DB_CONNECTION') ?: 'sqlite';
        if (! in_array($driver, ['mysql', 'mariadb', 'pgsql'], true)) {
            $this->markTestSkipped('Needs a lock-capable database (set DB_CONNECTION=pgsql). SQLite serializes requests.');
        }

        parent::setUp();
    }

    public function test_only_one_rider_wins_when_many_accept_simultaneously(): void
    {
        $customer = User::factory()->create(['role' => 'customer']);
        Wallet::updateOrCreate(['user_id' => $customer->id], ['balance' => 0, 'currency' => 'PHP']);
        $order = Order::factory()->create([
            'customer_id' => $customer->id,
            'service_id' => Service::factory()->create(['code' => 'LESGO'])->id,
            'status' => 'pending',
            'payment_method' => 'cash',
            'payment_status' => 'pending',
            'estimated_fare' => 100,
        ]);

        $riders = [];
        for ($i = 0; $i < self::WORKERS; $i++) {
            $user = User::factory()->create(['role' => 'driver']);
            $profile = DriverProfile::factory()->create([
                'user_id' => $user->id, 'status' => 'active', 'is_available' => true, 'package_tier' => 'basic',
            ]);
            RegistrationFeeService::ensurePaymentRecord($user)->update([
                'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
            ]);
            Wallet::updateOrCreate(['user_id' => $user->id], ['balance' => 1000.0, 'currency' => 'PHP']);
            $riders[] = [$user, $profile];
        }

        $startAt = microtime(true) + 3.0; // workers need time to boot; everyone fires at this instant
        $script = base_path('scripts/concurrency/accept-race-worker.php');
        $procs = [];
        foreach ($riders as $index => [$user]) {
            $cmd = [PHP_BINARY, $script, (string) $order->id, (string) $user->id, (string) $startAt];
            $proc = proc_open($cmd, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
            $this->assertIsResource($proc, 'could not start worker');
            $procs[$index] = [$proc, $pipes];
        }

        $statuses = [];
        foreach ($procs as $index => [$proc, $pipes]) {
            $statuses[$index] = (int) trim((string) stream_get_contents($pipes[1]));
            $stderr = stream_get_contents($pipes[2]);
            fclose($pipes[1]);
            fclose($pipes[2]);
            proc_close($proc);
            $this->assertNotSame(0, $statuses[$index], "worker {$index} produced no status: {$stderr}");
        }

        $winners = array_keys(array_filter($statuses, fn ($s) => $s === 200));
        $this->assertCount(1, $winners, 'exactly one rider must win: '.json_encode($statuses));
        foreach ($statuses as $i => $status) {
            if ($status !== 200) {
                $this->assertContains($status, [403, 409], "loser {$i} got an unexpected status");
            }
        }

        $order->refresh();
        $this->assertSame($riders[$winners[0]][1]->id, $order->driver_id);

        // Only the winner was charged the platform hold.
        foreach ($riders as $i => [$user]) {
            $balance = (float) Wallet::where('user_id', $user->id)->value('balance');
            $i === $winners[0]
                ? $this->assertLessThan(1000.0, $balance)
                : $this->assertEquals(1000.0, $balance, "loser {$i} was charged");
        }
    }

    /**
     * The reported case: several bookings reach one rider at the same instant, some
     * assigned automatically and some accepted by hand. Only one may stick.
     */
    public function test_one_rider_never_ends_up_with_two_bookings(): void
    {
        $rider = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create([
            'user_id' => $rider->id, 'status' => 'active', 'is_available' => true,
            'package_tier' => 'basic', 'vehicle_type' => 'tricycle',
        ]);
        $this->activatePartner($rider);
        Wallet::updateOrCreate(['user_id' => $rider->id], ['balance' => 1000.0, 'currency' => 'PHP']);
        DriverLocation::create([
            'driver_id' => $rider->id, 'latitude' => 8.4542, 'longitude' => 124.6319,
            'status' => 'online', 'recorded_at' => now(),
        ]);
        $service = Service::factory()->create(['code' => 'LESGO']);

        for ($round = 1; $round <= self::ROUNDS; $round++) {
            $orders = Order::factory()->count(self::WORKERS)->create([
                'service_id' => $service->id,
                'pickup_lat' => 8.4542, 'pickup_lng' => 124.6319,
                'vehicle_type' => 'tricycle', 'estimated_fare' => 100,
            ]);

            $statuses = $this->raceForRider($rider, $orders->all());

            $this->assertSame(1, count(array_keys($statuses, 200, true)), "round {$round}, exactly one booking sticks: ".json_encode($statuses));
            $this->assertSame(1, $profile->orders()->active()->count());
            $this->assertDatabaseCount('wallet_transactions', $round);

            // Finish the round: the rider is free again, the losing orders are gone.
            Order::query()->active()->update(['status' => 'completed']);
        }
    }

    /**
     * Assigns even-numbered orders automatically and has the rider accept the others, all at once.
     *
     * @param  list<Order>  $orders
     * @return list<int>
     */
    private function raceForRider(User $rider, array $orders): array
    {
        $startAt = microtime(true) + 3.0;
        $procs = [];
        foreach ($orders as $index => $order) {
            $cmd = $index % 2 === 0
                ? [PHP_BINARY, base_path('scripts/concurrency/auto-assign-worker.php'), (string) $order->id, (string) $startAt]
                : [PHP_BINARY, base_path('scripts/concurrency/accept-race-worker.php'), (string) $order->id, (string) $rider->id, (string) $startAt];
            $proc = proc_open($cmd, [1 => ['pipe', 'w'], 2 => ['pipe', 'w']], $pipes);
            $this->assertIsResource($proc, 'could not start worker');
            $procs[$index] = [$proc, $pipes];
        }

        $statuses = [];
        foreach ($procs as $index => [$proc, $pipes]) {
            $statuses[$index] = (int) trim((string) stream_get_contents($pipes[1]));
            $stderr = stream_get_contents($pipes[2]);
            fclose($pipes[1]);
            fclose($pipes[2]);
            proc_close($proc);
            $this->assertContains($statuses[$index], [200, 409], "worker {$index}: {$stderr}");
        }

        return $statuses;
    }
}
