<?php

namespace Tests\Feature;

use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Support\SqlDate;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Carbon;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/**
 * The analytics endpoints used MySQL-only HOUR()/YEAR()/MONTH()/YEARWEEK(), which do not exist in
 * PostgreSQL (production). These tests exercise every date-grouping path on whatever database the
 * suite runs on (SQLite locally, PostgreSQL in the pgsql CI job) and check the numbers.
 */
class AnalyticsPortableSqlTest extends TestCase
{
    use RefreshDatabase;

    private function seedCompletedOrders(): void
    {
        $service = Service::factory()->create(['code' => 'LESGO']);
        $customer = User::factory()->create(['role' => 'customer']);

        foreach ([
            ['2026-11-02 08:15:00', 100],
            ['2026-11-02 08:45:00', 50],
            ['2026-11-10 14:00:00', 70],
        ] as [$at, $fare]) {
            $order = Order::factory()->create([
                'customer_id' => $customer->id,
                'service_id' => $service->id,
                'status' => 'completed',
                'estimated_fare' => $fare,
                'actual_fare' => $fare,
            ]);
            $order->forceFill(['created_at' => Carbon::parse($at)])->saveQuietly();
        }
    }

    #[DataProvider('periods')]
    public function test_revenue_report_runs_and_totals_are_correct_for_every_period(string $period, int $groups): void
    {
        $this->seedCompletedOrders();
        $admin = User::factory()->create(['role' => 'admin']);

        $response = $this->actingAs($admin, 'sanctum')
            ->getJson("/api/v1/analytics/revenue?period={$period}&start_date=2026-11-01&end_date=2026-11-30")
            ->assertOk();

        $rows = collect($response->json('data.revenue_data') ?? $response->json('data.data') ?? $response->json('data'));
        $flat = $rows->filter(fn ($r) => is_array($r) && array_key_exists('revenue', $r));

        $this->assertCount($groups, $flat, "unexpected number of {$period} groups");
        $this->assertEqualsWithDelta(220.0, $flat->sum('revenue'), 0.001);
        $this->assertSame(3, (int) $flat->sum('orders'));
    }

    public static function periods(): array
    {
        return [
            'daily' => ['daily', 2],      // Nov 2 and Nov 10
            'weekly' => ['weekly', 2],    // two different weeks
            'monthly' => ['monthly', 1],  // November
        ];
    }

    public function test_service_demand_peak_hours_run_on_this_database(): void
    {
        $this->seedCompletedOrders();
        $admin = User::factory()->create(['role' => 'admin']);

        $this->actingAs($admin, 'sanctum')->getJson('/api/v1/analytics/services/demand')->assertOk();
    }

    public function test_realtime_stats_peak_hour_runs_on_this_database(): void
    {
        $admin = User::factory()->create(['role' => 'admin']);

        $this->actingAs($admin, 'sanctum')->getJson('/api/v1/realtime/stats')->assertOk();
    }

    public function test_expressions_extract_the_right_values_on_this_database(): void
    {
        $row = \Illuminate\Support\Facades\DB::selectOne(
            'select '.SqlDate::hour('t').' as h, '.SqlDate::year('t').' as y, '.SqlDate::month('t').' as m'
            .' from (select '.(\Illuminate\Support\Facades\DB::connection()->getDriverName() === 'pgsql'
                ? "CAST('2026-11-02 08:15:00' AS TIMESTAMP)"
                : "'2026-11-02 08:15:00'").' as t) x'
        );

        $this->assertSame([8, 2026, 11], [(int) $row->h, (int) $row->y, (int) $row->m]);
    }

    public function test_column_names_are_validated_before_interpolation(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        SqlDate::hour('created_at); drop table users; --');
    }
}
