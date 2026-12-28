<?php

namespace Tests\Feature;

use App\Jobs\GenerateDailyReportJob;
use App\Models\CustomerBehaviorMetric;
use App\Models\DailyMetric;
use App\Models\DailyReport;
use App\Models\DriverPerformanceMetric;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\RevenueAnalytics;
use App\Models\User;
use App\Services\AnalyticsService;
use Illuminate\Console\Scheduling\Schedule;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Carbon;
use Tests\TestCase;

/**
 * Timestamps are stored in UTC, but a report day runs from midnight to midnight
 * in the Philippines: 26 December is 25 Dec 16:00 to 26 Dec 15:59:59 UTC.
 */
class DailyReportPhilippineDayTest extends TestCase
{
    use RefreshDatabase;

    private User $customer;

    private DriverProfile $rider;

    protected function setUp(): void
    {
        parent::setUp();
        $this->travelTo('2026-12-26 16:05:00');

        $this->customer = User::factory()->create(['role' => 'customer', 'created_at' => '2026-12-01 00:00:00']);
        $this->rider = DriverProfile::factory()->create();
        $this->rider->user->forceFill(['role' => 'driver', 'created_at' => '2026-12-01 00:00:00'])->saveQuietly();

        foreach ([
            '2026-12-25 15:59:59' => 1,    // 25 Dec, 11:59:59 PM
            '2026-12-25 16:00:00' => 10,   // 26 Dec, midnight
            '2026-12-26 15:59:59' => 100,  // 26 Dec, 11:59:59 PM
            '2026-12-26 16:00:00' => 1000, // 27 Dec, midnight
        ] as $createdAt => $fare) {
            Order::factory()->create([
                'customer_id' => $this->customer->id,
                'driver_id' => $this->rider->id,
                'status' => 'completed',
                'estimated_fare' => $fare,
                'actual_fare' => null,
            ])->forceFill(['created_at' => $createdAt, 'driver_share' => $fare, 'platform_share' => 0])->saveQuietly();
        }
    }

    public function test_the_nightly_report_covers_a_philippine_day(): void
    {
        User::factory()->create(['role' => 'customer', 'created_at' => '2026-12-25 15:59:59']);
        User::factory()->create(['role' => 'customer', 'created_at' => '2026-12-25 16:00:00']);

        (new GenerateDailyReportJob('2026-12-26'))->handle();

        $report = DailyReport::sole();
        $this->assertSame('2026-12-26', $report->report_date->toDateString());
        $this->assertSame(2, (int) $report->completed_orders);
        $this->assertEqualsWithDelta(110, (float) $report->total_revenue, 0.001);
        $this->assertSame(1, (int) $report->new_users);
    }

    public function test_the_nightly_report_is_for_the_philippine_day_that_just_ended(): void
    {
        (new GenerateDailyReportJob)->handle();

        $this->assertSame('2026-12-26', DailyReport::sole()->report_date->toDateString());
    }

    public function test_the_nightly_report_runs_just_after_midnight_in_the_philippines(): void
    {
        $event = collect(app(Schedule::class)->events())
            ->sole(fn ($event) => str_contains((string) $event->description, 'GenerateDailyReportJob'));

        $this->assertTrue($event->isDue($this->app));
        $this->travelTo('2026-12-27 00:05:00');
        $this->assertFalse($event->isDue($this->app));
    }

    public function test_daily_metrics_cover_the_same_philippine_day(): void
    {
        app(AnalyticsService::class)->calculateDailyMetrics(Carbon::parse('2026-12-26'));

        $gross = RevenueAnalytics::where('revenue_type', 'gross')->sole();
        $this->assertSame('2026-12-26', $gross->date->toDateString());
        $this->assertEqualsWithDelta(110, (float) $gross->amount, 0.001);
        $this->assertSame(2, (int) $gross->transaction_count);
        $this->assertEqualsWithDelta(2, (float) DailyMetric::where('metric_key', 'total_orders')->sole()->metric_value, 0.001);
        $this->assertEqualsWithDelta(2, (float) DailyMetric::where('metric_key', 'completed_orders')->sole()->metric_value, 0.001);
        $this->assertEqualsWithDelta(110, (float) DailyMetric::where('metric_key', 'total_revenue')->sole()->metric_value, 0.001);
        $this->assertSame(2, (int) DriverPerformanceMetric::where('driver_id', $this->rider->user_id)->sole()->total_orders);
        // Customer figures are running totals up to the end of the day.
        $this->assertEqualsWithDelta(111, (float) CustomerBehaviorMetric::where('customer_id', $this->customer->id)->sole()->total_spent, 0.001);
    }

    public function test_the_command_calculates_yesterday_in_the_philippines(): void
    {
        $this->artisan('analytics:calculate')->assertSuccessful();

        $this->assertSame('2026-12-26', RevenueAnalytics::where('revenue_type', 'gross')->sole()->date->toDateString());
    }
}
