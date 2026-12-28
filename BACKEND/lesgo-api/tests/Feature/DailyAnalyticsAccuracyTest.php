<?php

namespace Tests\Feature;

use App\Jobs\GenerateDailyReportJob;
use App\Models\DailyReport;
use App\Models\DriverPerformanceMetric;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\RevenueAnalytics;
use App\Models\User;
use App\Services\AnalyticsService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

/**
 * Most completed orders never get an actual_fare: the estimate is the price.
 */
class DailyAnalyticsAccuracyTest extends TestCase
{
    use RefreshDatabase;

    private DriverProfile $rider;

    protected function setUp(): void
    {
        parent::setUp();
        // Noon in the Philippines, so UTC and the report day are the same date.
        $this->travelTo('2026-12-26 04:00:00');
        // Extra accounts, so a user id and a rider profile id never happen to match.
        User::factory()->count(4)->create(['role' => 'customer']);
        $this->rider = DriverProfile::factory()->create();

        foreach ([[60.90, null, 48.72, 12.18], [40, null, 28, 12], [60, 80, 64, 16]] as [$estimate, $actual, $rider, $platform]) {
            Order::factory()->create([
                'driver_id' => $this->rider->id,
                'status' => 'completed',
                'estimated_fare' => $estimate,
                'actual_fare' => $actual,
            ])->forceFill(['driver_share' => $rider, 'platform_share' => $platform])->saveQuietly();
        }
    }

    private function stored(string $type): RevenueAnalytics
    {
        return RevenueAnalytics::where('revenue_type', $type)->sole();
    }

    public function test_daily_revenue_counts_orders_charged_at_the_estimate(): void
    {
        app(AnalyticsService::class)->calculateDailyMetrics(today());

        $this->assertEqualsWithDelta(180.90, (float) $this->stored('gross')->amount, 0.001);
    }

    public function test_daily_platform_fee_is_the_share_lesgo_kept(): void
    {
        app(AnalyticsService::class)->calculateDailyMetrics(today());

        $this->assertEqualsWithDelta(40.18, (float) $this->stored('platform_fee')->amount, 0.001);
    }

    public function test_rider_performance_belongs_to_the_rider_who_drove(): void
    {
        app(AnalyticsService::class)->calculateDailyMetrics(today());

        $metric = DriverPerformanceMetric::where('driver_id', $this->rider->user_id)->sole();
        $this->assertSame(3, (int) $metric->completed_orders);
        $this->assertEqualsWithDelta(140.72, (float) $metric->total_revenue, 0.001);
    }

    public function test_the_command_calculates_one_day_unless_told_otherwise(): void
    {
        $this->artisan('analytics:calculate', ['--date' => today()->toDateString()])->assertSuccessful();

        $this->assertSame(1, RevenueAnalytics::where('revenue_type', 'gross')->count());
    }

    public function test_the_nightly_report_includes_cash_orders_and_later_edits(): void
    {
        // A rating or a proof photo touches the order long after the day has ended.
        $this->travel(2)->days();
        Order::query()->each(fn (Order $order) => $order->touch());

        (new GenerateDailyReportJob(now()->subDays(2)->toDateString()))->handle();

        $report = DailyReport::sole();
        $this->assertSame(3, (int) $report->completed_orders);
        $this->assertEqualsWithDelta(180.90, (float) $report->total_revenue, 0.001);
        $this->assertEqualsWithDelta(60.30, (float) $report->avg_fare, 0.001);
    }

    public function test_running_a_saved_day_again_corrects_it_instead_of_adding_a_second_one(): void
    {
        app(AnalyticsService::class)->calculateDailyMetrics(today());
        RevenueAnalytics::query()->update(['amount' => 1]);
        // Stored as a plain date, the way PostgreSQL keeps it.
        DB::table('daily_reports')->insert(['report_date' => today()->toDateString(), 'total_revenue' => 1]);

        app(AnalyticsService::class)->calculateDailyMetrics(today());
        (new GenerateDailyReportJob(today()->toDateString()))->handle();

        $this->assertEqualsWithDelta(180.90, (float) $this->stored('gross')->amount, 0.001);
        $this->assertEqualsWithDelta(40.18, (float) $this->stored('platform_fee')->amount, 0.001);
        $this->assertEqualsWithDelta(180.90, (float) DailyReport::sole()->total_revenue, 0.001);
    }
}
