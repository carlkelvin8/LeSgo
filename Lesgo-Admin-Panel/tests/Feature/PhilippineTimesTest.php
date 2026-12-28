<?php

namespace Tests\Feature;

use App\Models\AuditLog;
use App\Models\DailyReport;
use App\Models\Order;
use App\Models\SecurityEvent;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Symfony\Component\Finder\Finder;
use Tests\TestCase;

/** Timestamps are stored in UTC; the panel shows and filters them in Philippine time (UTC+8). */
class PhilippineTimesTest extends TestCase
{
    use RefreshDatabase;

    private User $customer;

    private Order $evening;

    private Order $afterMidnight;

    protected function setUp(): void
    {
        parent::setUp();
        // 1:00 AM on 27 December in the Philippines, still the 26th in UTC.
        $this->travelTo('2026-12-26 17:00:00');

        $admin = User::factory()->create(['role' => 'admin', 'is_active' => true]);
        $admin->forceFill(['created_at' => '2026-01-01 00:00:00'])->saveQuietly();
        $this->customer = User::factory()->create(['role' => 'customer']);
        $this->customer->forceFill(['created_at' => '2026-12-26 16:30:00'])->saveQuietly();
        $service = Service::create(['name' => 'LesGo', 'code' => 'lesgo', 'is_active' => true]);

        [$this->evening, $this->afterMidnight] = array_map(function (array $order) use ($service) {
            $model = Order::create(['customer_id' => $this->customer->id, 'service_id' => $service->id,
                'status' => 'completed', 'payment_method' => 'cash', 'estimated_fare' => $order[1]]);
            $model->forceFill(['created_at' => $order[0]])->saveQuietly();

            return $model;
        }, [
            ['2026-12-26 15:45:00', 100],  // 26 Dec, 11:45 PM
            ['2026-12-26 16:20:00', 1000], // 27 Dec, 12:20 AM
        ]);

        $this->actingAs($admin);
    }

    public function test_the_dashboard_charts_group_by_philippine_day(): void
    {
        $page = $this->get(route('admin.dashboard', ['days' => 2]))->assertOk();

        $this->assertSame(['2026-12-26' => 100.0, '2026-12-27' => 1000.0], $page->viewData('dailyRevenue')->pluck('total', 'date')->all());
        $this->assertSame(['2026-12-27' => 1], $page->viewData('dailyUsers')->pluck('total', 'date')->all());

        $today = $this->get(route('admin.dashboard', ['days' => 1]))->assertOk();
        $this->assertSame(['2026-12-27' => 1000.0], $today->viewData('dailyRevenue')->pluck('total', 'date')->all());
    }

    public function test_order_pages_and_the_export_show_philippine_time(): void
    {
        $this->get(route('admin.orders.index'))->assertOk()->assertSee('Dec 27, 2026 00:20')->assertDontSee('Dec 26, 2026 16:20');
        $this->get(route('admin.orders.show', $this->afterMidnight))->assertOk()->assertSee('Dec 27, 2026 00:20');
        $this->assertStringContainsString('2026-12-27 00:20:00', $this->get(route('admin.orders.export'))->assertOk()->streamedContent());
    }

    public function test_order_and_payment_filters_use_philippine_days(): void
    {
        $day = ['date_from' => '2026-12-27', 'date_to' => '2026-12-27'];

        $this->assertSame([$this->afterMidnight->id], $this->get(route('admin.orders.index', $day))->assertOk()->viewData('orders')->pluck('id')->all());
        $this->get(route('admin.payments.index', $day))->assertOk()->assertSee('1,000.00')->assertDontSee('₱100.00');
    }

    public function test_wallet_and_audit_filters_use_philippine_days(): void
    {
        $wallet = Wallet::create(['user_id' => $this->customer->id, 'balance' => 0, 'currency' => 'PHP']);
        foreach (['2026-12-26 15:45:00' => 'evening', '2026-12-26 16:20:00' => 'after midnight'] as $at => $description) {
            $wallet->transactions()->create(['type' => 'credit', 'amount' => 1, 'balance_before' => 0, 'balance_after' => 1, 'description' => $description])
                ->forceFill(['created_at' => $at])->saveQuietly();
            AuditLog::query()->forceCreate(['event_type' => $description, 'event_category' => 'test', 'action' => 'test', 'description' => $description, 'occurred_at' => $at]);
        }
        $day = ['date_from' => '2026-12-27', 'date_to' => '2026-12-27'];

        $rows = $this->get(route('admin.wallets.transactions', ['wallet' => $wallet] + $day))->assertOk()->assertSee('Dec 27, 2026 00:20')->viewData('transactions');
        $this->assertSame(['after midnight'], $rows->pluck('description')->all());
        $logs = $this->get(route('admin.audit-logs.index', $day + ['event_category' => 'test']))->assertOk()->viewData('logs');
        $this->assertSame(['after midnight'], $logs->pluck('description')->all());
    }

    public function test_the_records_pages_show_and_filter_philippine_time(): void
    {
        foreach (['2026-12-26 15:45:00' => 'EVENING', '2026-12-26 16:20:00' => 'MIDNIGHT'] as $at => $code) {
            DB::table('vouchers')->insert(['code' => $code, 'title' => $code, 'type' => 'fixed', 'value' => 1, 'created_at' => $at, 'updated_at' => $at]);
        }

        $this->get(route('admin.data.index', ['dataset' => 'vouchers', 'date_from' => '2026-12-27', 'date_to' => '2026-12-27']))
            ->assertOk()->assertSee('MIDNIGHT')->assertDontSee('EVENING');
        $this->get(route('admin.data.show', ['dataset' => 'vouchers', 'id' => DB::table('vouchers')->where('code', 'MIDNIGHT')->value('id')]))
            ->assertOk()->assertSee('2026-12-27 00:20:00');
    }

    public function test_events_resolved_today_counts_the_philippine_day(): void
    {
        foreach (['2026-12-26 15:45:00', '2026-12-26 16:20:00'] as $at) {
            SecurityEvent::query()->forceCreate(['event_type' => 'test', 'severity' => 'low', 'description' => 'test', 'is_resolved' => true, 'resolved_at' => $at]);
        }

        $this->assertSame(1, $this->get(route('admin.security-events.index'))->assertOk()->viewData('summary')['resolved_today']);
    }

    /** The nightly job in the API fills the same row, so both must count the same way. */
    public function test_generate_counts_like_the_nightly_report(): void
    {
        $rider = User::factory()->create(['role' => 'driver']);
        $rider->forceFill(['created_at' => '2026-12-26 16:10:00'])->saveQuietly();
        $this->afterMidnight->forceFill(['actual_distance_m' => 4000])->saveQuietly();
        $cancelled = $this->afterMidnight->replicate(['order_number'])->forceFill(['status' => 'cancelled', 'actual_distance_m' => 9000]);
        $cancelled->saveQuietly();

        $this->post(route('admin.reports.generate'), ['date_from' => '2026-12-27'])->assertSessionHasNoErrors();
        $stored = DailyReport::sole();
        $this->assertSame([1, 1, 4], [(int) $stored->new_users, (int) $stored->new_drivers, (int) $stored->total_distance_km]);

        $stored->delete();
        $live = $this->get(route('admin.reports.daily', '2026-12-27'))->assertOk()->viewData('report');
        $this->assertSame([1, 1, 4], [(int) $live->new_users, (int) $live->new_drivers, (int) $live->total_distance_km]);
    }

    public function test_no_page_formats_a_stored_timestamp_in_utc(): void
    {
        $timestamps = 'created_at|updated_at|occurred_at|submitted_at|reviewed_at|requested_at|processed_at|approved_at|activated_at|waived_at|payment_date|paid_at|sent_at|read_at|proof_uploaded_at|event_time|moderated_at|resolved_at|registration_expires_at';
        $found = [];
        foreach (Finder::create()->files()->name('*.blade.php')->in(resource_path('views')) as $file) {
            preg_match_all("/(?:{$timestamps})(?:'\\])?\\)?\\??->format\\(/", $file->getContents(), $matches);
            foreach ($matches[0] as $match) {
                $found[] = $file->getRelativePathname().': '.$match;
            }
        }

        $this->assertSame([], $found);
    }
}
