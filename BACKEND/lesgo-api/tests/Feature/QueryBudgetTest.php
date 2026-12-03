<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Services\RegistrationFeeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

/**
 * Query-count regression guards for the hottest endpoints (isolated SQLite, deterministic data).
 *
 * The order list must cost the same number of queries for 5 orders as for 25: any per-row query
 * (N+1) shows up here as the count growing with the data.
 */
class QueryBudgetTest extends TestCase
{
    use RefreshDatabase;

    private function countQueries(callable $request): int
    {
        DB::connection()->enableQueryLog();
        DB::connection()->flushQueryLog();
        $request();
        $count = count(DB::connection()->getQueryLog());
        DB::connection()->disableQueryLog();

        return $count;
    }

    private function seedOrders(User $customer, int $n): void
    {
        $service = Service::factory()->create(['code' => 'LESGO']);
        $driverUser = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create(['user_id' => $driverUser->id, 'status' => 'active']);

        Order::factory()->count($n)->create([
            'customer_id' => $customer->id,
            'service_id' => $service->id,
            'driver_id' => $profile->id,
            'status' => 'in_progress',
        ]);
    }

    public function test_customer_order_list_query_count_does_not_grow_with_the_number_of_orders(): void
    {
        $customer = User::factory()->create(['role' => 'customer']);
        $this->seedOrders($customer, 5);

        $small = $this->countQueries(fn () => $this->actingAs($customer, 'sanctum')
            ->getJson('/api/v1/orders?per_page=100')->assertOk());

        $this->seedOrders($customer, 20);

        $large = $this->countQueries(fn () => $this->actingAs($customer, 'sanctum')
            ->getJson('/api/v1/orders?per_page=100')->assertOk());

        $this->assertSame($small, $large, "order list is N+1: {$small} queries for 5 orders, {$large} for 25");
        $this->assertLessThanOrEqual(25, $large, 'order list exceeded its query budget');
    }

    public function test_driver_location_ping_stays_within_its_query_budget(): void
    {
        $user = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create(['user_id' => $user->id, 'status' => 'active', 'is_available' => true]);
        RegistrationFeeService::ensurePaymentRecord($user)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);

        $queries = $this->countQueries(fn () => $this->actingAs($user, 'sanctum')
            ->patchJson("/api/v1/drivers/{$profile->id}/location", ['last_latitude' => 16.6, 'last_longitude' => 121.0])
            ->assertOk());

        // This runs every few seconds per active rider, so it must stay cheap.
        $this->assertLessThanOrEqual(20, $queries, "location ping used {$queries} queries");
        fwrite(STDERR, "\n[perf] driver location ping: {$queries} queries\n");
    }
}
