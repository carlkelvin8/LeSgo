<?php

namespace Tests\Feature;

use App\Jobs\DeliverAdminNotification;
use App\Models\Notification;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Queue;
use Tests\TestCase;

class DashboardAndAudienceTest extends TestCase
{
    use RefreshDatabase;

    private function admin(): User
    {
        return User::factory()->create(['role' => 'admin', 'admin_role' => 'super_admin', 'is_active' => true]);
    }

    public function test_the_chart_code_is_part_of_the_bundle_that_starts_alpine(): void
    {
        $app = file_get_contents(resource_path('js/app.js'));

        $this->assertStringContainsString("import dashboardCharts from './dashboard-charts';", $app);
        $this->assertLessThan(strpos($app, 'Alpine.start()'), strpos($app, 'window.dashboardCharts = dashboardCharts;'));
        $this->actingAs($this->admin())->get(route('admin.dashboard'))->assertOk()
            ->assertSee('orderStatusLabels', false)->assertDontSee('chart.umd', false);
    }

    public function test_the_dashboard_cards_link_to_their_pages(): void
    {
        $this->actingAs($this->admin())->get(route('admin.dashboard'))->assertOk()
            ->assertSee('href="'.route('admin.ratings.index').'"', false)
            ->assertDontSee('href=&quot;', false);
    }

    public function test_the_merchant_audience_reaches_every_kind_of_merchant(): void
    {
        Queue::fake();
        $expected = [];
        foreach (['partner_admin', 'partner', 'partner_staff'] as $role) {
            $expected[] = User::factory()->create(['role' => $role, 'is_active' => true])->id;
        }
        User::factory()->create(['role' => 'customer', 'is_active' => true]);
        User::factory()->create(['role' => 'partner_admin', 'is_active' => false]);

        $this->actingAs($this->admin())->post(route('admin.notifications.store'), [
            'recipient_type' => 'role', 'recipient_role' => 'partner', 'type' => 'admin.announcement',
            'title' => 'Hello', 'body' => 'Merchants only', 'channel' => 'in_app',
        ])->assertSessionHasNoErrors();

        $this->assertEqualsCanonicalizing($expected, Notification::pluck('user_id')->all());
        Queue::assertPushed(DeliverAdminNotification::class, 3);
    }
}
