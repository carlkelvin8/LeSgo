<?php

namespace Tests\Feature;

use App\Models\DailyReport;
use App\Models\Order;
use App\Models\RevenueAnalytics;
use App\Models\Service;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/**
 * Timestamps are stored in UTC, but a report day runs from midnight to midnight
 * in the Philippines: 26 December is 25 Dec 16:00 to 26 Dec 15:59:59 UTC.
 */
class PhilippineDayReportsTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        // 1:00 AM on 27 December in the Philippines, still the 26th in UTC.
        $this->travelTo('2026-12-26 17:00:00');

        $admin = User::factory()->create(['role' => 'admin', 'is_active' => true]);
        $admin->forceFill(['created_at' => '2026-01-01 00:00:00'])->saveQuietly();
        $customer = User::factory()->create(['role' => 'customer']);
        $customer->forceFill(['created_at' => '2026-12-25 16:00:00'])->saveQuietly();
        $service = Service::create(['name' => 'LesGo', 'code' => 'lesgo', 'is_active' => true]);

        foreach ([
            '2026-12-25 15:59:59' => 1,    // 25 Dec, 11:59:59 PM
            '2026-12-25 16:00:00' => 10,   // 26 Dec, midnight
            '2026-12-26 15:59:59' => 100,  // 26 Dec, 11:59:59 PM
            '2026-12-26 16:00:00' => 1000, // 27 Dec, midnight
        ] as $createdAt => $fare) {
            Order::create([
                'customer_id' => $customer->id,
                'service_id' => $service->id,
                'status' => 'completed',
                'payment_method' => 'cash',
                'estimated_fare' => $fare,
            ])->forceFill(['created_at' => $createdAt])->saveQuietly();
        }

        $this->actingAs($admin);
    }

    public function test_the_daily_page_covers_a_philippine_day(): void
    {
        $report = $this->get(route('admin.reports.daily', '2026-12-26'))->assertOk()->viewData('report');

        $this->assertSame('2026-12-26', $report->report_date->toDateString());
        $this->assertSame(2, $report->completed_orders);
        $this->assertEqualsWithDelta(110, $report->total_revenue, 0.001);
        $this->assertSame(1, $report->new_users);
    }

    public function test_generate_stores_a_philippine_day(): void
    {
        $this->post(route('admin.reports.generate'), ['date_from' => '2026-12-26'])->assertSessionHasNoErrors();

        $report = DailyReport::sole();
        $this->assertSame('2026-12-26', $report->report_date->toDateString());
        $this->assertSame(2, (int) $report->completed_orders);
        $this->assertEqualsWithDelta(110, (float) $report->total_revenue, 0.001);
        $this->assertEqualsWithDelta(110, (float) RevenueAnalytics::sole()->amount, 0.001);
    }

    public function test_generate_accepts_today_in_the_philippines_but_not_tomorrow(): void
    {
        $this->post(route('admin.reports.generate'), ['date_from' => '2026-12-27', 'date_to' => '2026-12-27'])
            ->assertSessionHasNoErrors();
        $this->assertEqualsWithDelta(1000, (float) DailyReport::sole()->total_revenue, 0.001);

        $this->post(route('admin.reports.generate'), ['date_from' => '2026-12-28'])->assertSessionHasErrors('date_from');
        $this->post(route('admin.reports.generate'), ['report_date' => '2026-12-28'])->assertSessionHasErrors('report_date');
        $this->post(route('admin.reports.generate'), ['date_from' => '2026-12-27', 'date_to' => '2026-12-28'])
            ->assertSessionHasErrors('date_to');
    }

    public function test_the_generate_form_offers_yesterday_in_the_philippines(): void
    {
        $this->get(route('admin.reports.index'))->assertOk()
            ->assertSee('name="date_from" value="2026-12-26" max="2026-12-27"', false)
            ->assertSee('name="date_to" value="2026-12-26" max="2026-12-27"', false);
    }

    public function test_live_revenue_is_listed_by_philippine_day(): void
    {
        $response = $this->get(route('admin.reports.revenue', ['date_from' => '2026-12-26', 'date_to' => '2026-12-27']))->assertOk();

        $this->assertSame(
            ['2026-12-26' => 110.0, '2026-12-27' => 1000.0],
            $response->viewData('byDate')->mapWithKeys(fn ($day) => [$day->date->toDateString() => $day->total_amount])->all()
        );
    }

    public function test_the_printed_report_shows_philippine_time(): void
    {
        $this->get(route('admin.reports.daily', ['2026-12-26', 'print' => 1]))->assertOk()
            ->assertSee('December 27, 2026 at 1:00 AM');
    }

    public function test_the_analytics_page_uses_philippine_days_and_hours(): void
    {
        $response = $this->get(route('admin.analytics.index'))->assertOk();

        $trend = array_combine($response->viewData('trendLabels'), $response->viewData('trendRevenue'));
        $this->assertSame([1.0, 110.0, 1000.0], array_map(floatval(...), [$trend['Dec 25'], $trend['Dec 26'], $trend['Dec 27']]));
        $this->assertSame(['Dec 26'], $response->viewData('dailyUserLabels'));
        // Midnight has two orders and 11 PM has two; none of them were placed at 4 PM.
        $hours = $response->viewData('hourlyValues');
        $this->assertSame([2, 2, 0], [$hours[0], $hours[23], $hours[16]]);

        $today = $response->viewData('todayMetrics')['operations']->pluck('metric_value', 'metric_key');
        $this->assertSame(1, (int) $today['total_orders_today']);
        $this->assertEqualsWithDelta(1000, (float) $today['total_revenue_today'], 0.001);
        $this->assertSame(0, (int) $today['new_users_today']);
    }
}
