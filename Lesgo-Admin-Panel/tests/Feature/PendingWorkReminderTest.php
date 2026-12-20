<?php

namespace Tests\Feature;

use App\Models\DocumentVerification;
use App\Models\Order;
use App\Models\SupportTicket;
use App\Models\User;
use App\Services\PendingWorkService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

class PendingWorkReminderTest extends TestCase
{
    use RefreshDatabase;

    private function admin(string $role = 'super_admin', array $extra = []): User
    {
        return User::factory()->create(array_merge(['role' => 'admin', 'admin_role' => $role, 'is_active' => true], $extra));
    }

    private function verification(string $status, ?User $user = null): DocumentVerification
    {
        return DocumentVerification::create([
            'user_id' => ($user ?? User::factory()->create(['role' => 'customer']))->id,
            'document_type' => 'valid_id', 'document_number' => 'X1', 'document_urls' => ['https://example.test/a.jpg'],
            'status' => $status, 'submitted_at' => now()->subDays(2),
        ]);
    }

    private function order(string $status, array $extra = []): int
    {
        $customer = User::factory()->create(['role' => 'customer']);
        $serviceId = DB::table('services')->value('id') ?? DB::table('services')->insertGetId([
            'code' => 'LESGO', 'name' => 'LesGo', 'base_fare' => 40, 'per_km_rate' => 10, 'minimum_fare' => 40,
            'created_at' => now(), 'updated_at' => now(),
        ]);

        return DB::table('orders')->insertGetId(array_merge([
            'customer_id' => $customer->id, 'service_id' => $serviceId, 'status' => $status,
            'pickup_address' => 'A', 'dropoff_address' => 'B', 'pickup_lat' => 14.5, 'pickup_lng' => 121,
            'dropoff_lat' => 14.6, 'dropoff_lng' => 121.1, 'created_at' => now(), 'updated_at' => now(),
        ], $extra));
    }

    private function ticket(string $status, string $priority = 'medium'): SupportTicket
    {
        return SupportTicket::create([
            'ticket_number' => 'TKT-'.uniqid(), 'user_id' => User::factory()->create(['role' => 'customer'])->id,
            'subject' => "Ticket {$status}", 'description' => 'd', 'category' => 'other',
            'priority' => $priority, 'status' => $status,
        ]);
    }

    private function counts(User $admin): array
    {
        return collect(app(PendingWorkService::class)->summary($admin)['items'])->pluck('count', 'key')->all();
    }

    private function seedMixedWork(): void
    {
        foreach (['pending', 'under_review', 'approved', 'rejected', 'expired'] as $status) {
            $this->verification($status);
        }
        foreach (['pending', 'accepted', 'in_transit', 'completed', 'cancelled'] as $status) {
            $this->order($status);
        }
        foreach (['open', 'in_progress', 'waiting_customer', 'waiting_internal', 'resolved', 'closed', 'cancelled'] as $status) {
            $this->ticket($status);
        }
    }

    public function test_only_unresolved_work_is_counted(): void
    {
        $this->seedMixedWork();

        $this->assertSame(['verifications' => 2, 'bookings' => 3, 'tickets' => 4], $this->counts($this->admin()));
    }

    public function test_bookings_scheduled_for_later_are_not_due_yet(): void
    {
        $this->order('scheduled', ['scheduled_at' => now()->addDay()]);
        $this->order('scheduled', ['scheduled_delivery_time' => now()->addHours(3)]);
        $this->order('scheduled', ['scheduled_at' => now()->subHour()]);

        $this->assertSame(1, $this->counts($this->admin())['bookings']);
    }

    public function test_verifications_of_deleted_accounts_are_ignored(): void
    {
        $gone = User::factory()->create(['role' => 'customer']);
        $this->verification('pending', $gone);
        $gone->delete();

        $this->assertSame(0, $this->counts($this->admin())['verifications']);
    }

    public function test_every_page_shows_the_banner_and_sidebar_badges(): void
    {
        $this->seedMixedWork();

        $response = $this->actingAs($this->admin())->get(route('admin.profile.edit'))->assertOk();

        $response->assertSee('data-pending-banner', false)
            ->assertSee('<strong data-pending-total>9</strong>', false)
            ->assertSee('data-pending-badge="verifications"', false)
            ->assertSee('data-pending-badge="bookings"', false)
            ->assertSee('data-pending-badge="tickets"', false)
            ->assertSee(route('admin.document-verifications.index', ['status' => 'unresolved']))
            ->assertSee('1 not yet reviewed')
            ->assertSee('1 waiting for a rider');
    }

    public function test_the_popup_appears_once_per_sign_in_while_the_banner_stays(): void
    {
        $this->ticket('open', 'urgent');
        $admin = $this->admin();

        $this->actingAs($admin)->get(route('admin.dashboard'))->assertSee('data-pending-popup', false)->assertSee('1 high or urgent');
        $this->get(route('admin.dashboard'))->assertDontSee('data-pending-popup', false)->assertSee('data-pending-banner', false);
    }

    public function test_nothing_pending_means_no_visible_reminder(): void
    {
        $response = $this->actingAs($this->admin())->get(route('admin.dashboard'))->assertOk();

        $response->assertDontSee('data-pending-popup', false);
        $this->assertMatchesRegularExpression('/data-pending-banner role="status"\s+hidden/', $response->getContent());
    }

    public function test_admins_only_see_the_areas_they_may_open(): void
    {
        $this->seedMixedWork();
        $support = $this->admin('support');
        $expected = [];
        foreach (['verifications.manage' => 'verifications', 'orders.view' => 'bookings', 'tickets.manage' => 'tickets'] as $permission => $key) {
            if ($support->hasAdminPermission($permission)) {
                $expected[] = $key;
            }
        }

        $this->assertSame($expected, array_keys($this->counts($support)));
        $this->assertLessThan(3, count($expected), 'The support role should not see everything.');
    }

    public function test_the_refresh_endpoint_returns_fresh_counts_without_extending_the_session(): void
    {
        $ticket = $this->ticket('open');
        $admin = $this->admin();

        $this->actingAs($admin)->withSession(['admin_last_activity' => $before = now()->subMinutes(5)->timestamp])
            ->getJson(route('admin.pending-work'))
            ->assertOk()->assertJsonPath('total', 1)
            ->assertSessionHas('admin_last_activity', $before);

        $ticket->update(['status' => 'resolved']);
        $this->getJson(route('admin.pending-work'))->assertJsonPath('total', 0);
    }

    public function test_the_refresh_endpoint_is_for_admins_only(): void
    {
        $this->get(route('admin.pending-work'))->assertRedirect(route('admin.login'));
        $this->actingAs(User::factory()->create(['role' => 'customer']))->get(route('admin.pending-work'))->assertForbidden();
    }

    public function test_the_unresolved_filter_lists_exactly_what_the_reminder_counts(): void
    {
        $this->seedMixedWork();
        $this->actingAs($this->admin());

        $this->assertSame(2, $this->get(route('admin.document-verifications.index', ['status' => 'unresolved']))->assertOk()->viewData('verifications')->total());
        $this->assertSame(3, $this->get(route('admin.orders.index', ['status' => 'unresolved']))->assertOk()->viewData('orders')->total());
        $this->assertSame(4, $this->get(route('admin.tickets.index', ['status' => 'unresolved']))->assertOk()->viewData('tickets')->total());

        $csv = $this->get(route('admin.orders.export', ['status' => 'unresolved']))->assertOk()->streamedContent();
        $this->assertCount(4, array_filter(explode("\n", $csv)), 'header plus three unresolved bookings');
    }
}
