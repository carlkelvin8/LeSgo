<?php

namespace Tests\Feature;

use App\Models\DailyReport;
use App\Models\Order;
use App\Models\RevenueAnalytics;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class PlatformShareReportingTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        $this->actingAs(User::factory()->create(['role' => 'admin', 'admin_role' => 'super_admin', 'is_active' => true]));
    }

    private function completed(float $estimate, ?float $actual, float $platform): Order
    {
        $order = Order::factory()->create([
            'status' => 'completed', 'payment_method' => 'cash',
            'estimated_fare' => $estimate, 'actual_fare' => $actual,
        ]);
        $order->forceFill(['platform_share' => $platform, 'driver_share' => ($actual ?? $estimate) - $platform])->saveQuietly();

        return $order;
    }

    public function test_an_order_shows_the_share_lesgo_kept(): void
    {
        $order = $this->completed(60.90, null, 12.18);

        $this->get(route('admin.orders.show', $order))->assertOk()
            ->assertSeeInOrder(['Platform Fee', '12.18', 'Driver Share', '48.72']);
    }

    public function test_an_order_charged_at_the_estimate_does_not_claim_an_actual_fare_of_zero(): void
    {
        $order = $this->completed(60.90, null, 12.18);

        $this->get(route('admin.orders.show', $order))->assertOk()
            ->assertSeeInOrder(['Actual', '—', 'Platform Fee']);
    }

    public function test_live_revenue_report_shows_lesgos_share_and_true_averages(): void
    {
        $this->completed(60, null, 12);
        $this->completed(100, 140, 28);

        $view = $this->get(route('admin.reports.revenue'))->assertOk();

        $this->assertEqualsWithDelta(200, $view->viewData('summary')->total_revenue, 0.001);
        $this->assertEqualsWithDelta(40, $view->viewData('byType')->firstWhere('revenue_type', 'platform_fee')->total_amount, 0.001);
        $this->assertEqualsWithDelta(100, $view->viewData('bySource')->sole()->avg_transaction, 0.001);
    }

    public function test_the_platform_fee_is_not_added_on_top_of_the_revenue_it_comes_from(): void
    {
        $this->completed(100, null, 20);
        foreach (['gross' => 100, 'platform_fee' => 20] as $type => $amount) {
            RevenueAnalytics::create([
                'date' => today(), 'revenue_type' => $type, 'revenue_source' => 'orders',
                'amount' => $amount, 'transaction_count' => 1,
            ]);
        }

        $summary = $this->get(route('admin.reports.revenue'))->assertOk()->viewData('summary');
        $this->assertEqualsWithDelta(100, (float) $summary->total_revenue, 0.001);
        $this->assertSame(1, (int) $summary->total_transactions);

        $stats = $this->get(route('admin.analytics.index'))->assertOk()->viewData('stats');
        $this->assertEqualsWithDelta(100, (float) $stats['total_revenue'], 0.001);
        $this->assertSame(1, (int) $stats['total_transactions']);
    }

    public function test_the_daily_average_fare_counts_orders_charged_at_the_estimate(): void
    {
        $this->completed(60, null, 12);
        $this->completed(100, 140, 28);

        $report = $this->get(route('admin.reports.daily', today(DailyReport::TIMEZONE)->toDateString()))->assertOk()->viewData('report');

        $this->assertEqualsWithDelta(100, $report->avg_fare, 0.001);
    }
}
