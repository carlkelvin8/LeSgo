<?php

namespace Tests\Feature;

use App\Models\Partner;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class AccountTabsTest extends TestCase
{
    use RefreshDatabase;

    private User $admin;

    /** @var array<string, User> */
    private array $people = [];

    protected function setUp(): void
    {
        parent::setUp();
        $this->admin = User::factory()->create(['role' => 'admin', 'admin_role' => 'super_admin', 'name' => 'Zed Admin', 'is_active' => true]);
        $i = 10;
        foreach (['customer' => 'Carla Customer', 'driver' => 'Dino Driver', 'partner_admin' => 'Mara Merchant', 'partner' => 'Olga Oldstore', 'partner_staff' => 'Stan Staff'] as $role => $name) {
            $this->people[$role] = User::factory()->create(['role' => $role, 'name' => $name, 'created_at' => now()->subDays($i--)]);
        }
        $this->actingAs($this->admin);
    }

    private function names(array $query): array
    {
        return $this->get(route('admin.users.index', $query))->assertOk()->viewData('users')->pluck('name')->all();
    }

    public function test_the_users_page_lists_only_customers_by_default(): void
    {
        $this->assertSame(['Carla Customer'], $this->names([]));
        $this->assertSame(['Carla Customer'], $this->names(['tab' => 'customers']));
        $this->assertSame(['Carla Customer'], $this->names(['tab' => 'nonsense']));
    }

    public function test_each_tab_lists_only_its_own_kind(): void
    {
        $this->assertEqualsCanonicalizing(['Mara Merchant', 'Olga Oldstore', 'Stan Staff'], $this->names(['tab' => 'merchants']));
        $this->assertSame(['Stan Staff'], $this->names(['tab' => 'merchants', 'type' => 'staff']));
        $this->assertEqualsCanonicalizing(['Mara Merchant', 'Olga Oldstore'], $this->names(['tab' => 'merchants', 'type' => 'owner']));
        $this->assertSame(['Dino Driver'], $this->names(['tab' => 'drivers']));
        $this->assertSame(['Zed Admin'], $this->names(['tab' => 'admins']));
        $this->assertCount(6, $this->names(['tab' => 'all']));
    }

    public function test_old_role_links_open_the_matching_tab(): void
    {
        $this->assertSame(['Dino Driver'], $this->names(['role' => 'driver']));
        $this->assertCount(3, $this->names(['role' => 'partner']));
    }

    public function test_tabs_show_counts_that_follow_the_search(): void
    {
        $counts = $this->get(route('admin.users.index'))->viewData('counts');
        $this->assertSame([1, 3, 1, 1, 6], [$counts['customers'], $counts['merchants'], $counts['drivers'], $counts['admins'], $counts['all']]);

        $counts = $this->get(route('admin.users.index', ['search' => 'mara']))->viewData('counts');
        $this->assertSame([0, 1], [$counts['customers'], $counts['merchants']]);
    }

    public function test_accounts_can_be_sorted_inside_a_tab(): void
    {
        $this->assertSame(['Stan Staff', 'Olga Oldstore', 'Mara Merchant'], $this->names(['tab' => 'merchants']));
        $this->assertSame(['Mara Merchant', 'Olga Oldstore', 'Stan Staff'], $this->names(['tab' => 'merchants', 'sort' => 'oldest']));
        User::factory()->create(['role' => 'partner_admin', 'name' => 'aaron lowercase']);
        $this->assertSame(['aaron lowercase', 'Mara Merchant', 'Olga Oldstore', 'Stan Staff'], $this->names(['tab' => 'merchants', 'sort' => 'name_asc']));
        $this->assertSame('Stan Staff', $this->names(['tab' => 'merchants', 'sort' => 'name_desc'])[0]);
        $this->assertCount(4, $this->names(['tab' => 'merchants', 'sort' => 'drop table']));
    }

    public function test_the_merchants_tab_names_the_store(): void
    {
        $store = Partner::factory()->create(['user_id' => $this->people['partner_admin']->id, 'name' => 'Mara Eatery']);

        $this->get(route('admin.users.index', ['tab' => 'merchants']))->assertSee('Mara Eatery')->assertSee('No store yet')->assertSee('Merchant staff');
        $this->get(route('admin.partners.index'))->assertOk()->assertSee('data-tab="partners"', false)->assertSee('Mara Eatery')->assertDontSee('Carla Customer');
        $this->assertSame($store->id, Partner::first()->id);
    }

    public function test_export_follows_the_open_tab(): void
    {
        $csv = $this->get(route('admin.users.export', ['tab' => 'merchants']))->assertOk()->streamedContent();

        $this->assertStringContainsString('Mara Merchant', $csv);
        $this->assertStringNotContainsString('Carla Customer', $csv);
        $this->assertStringNotContainsString('Dino Driver', $csv);
    }

    public function test_editing_a_merchant_does_not_turn_them_into_a_customer(): void
    {
        foreach (['partner_admin', 'partner', 'partner_staff'] as $role) {
            $user = $this->people[$role];
            $this->get(route('admin.users.edit', $user))->assertOk()
                ->assertSee('<option value="'.$role.'" selected>', false);

            $this->put(route('admin.users.update', $user), [
                'name' => $user->name.' Renamed', 'email' => $user->email, 'role' => $role, 'is_active' => 1,
            ])->assertSessionHasNoErrors();
            $this->assertSame($role, $user->fresh()->role);
        }
    }

    public function test_a_customer_cannot_be_made_into_store_staff_from_the_user_form(): void
    {
        $user = $this->people['customer'];

        $this->put(route('admin.users.update', $user), [
            'name' => $user->name, 'email' => $user->email, 'role' => 'partner_staff', 'is_active' => 1,
        ])->assertSessionHasErrors('role');
    }

    public function test_adding_from_the_merchants_tab_creates_a_merchant(): void
    {
        $this->get(route('admin.users.create', ['role' => 'partner_admin']))->assertSee('<option value="partner_admin" selected>', false);

        $this->post(route('admin.users.store'), [
            'name' => 'New Merchant', 'email' => 'new-merchant@example.test', 'role' => 'partner_admin',
            'password' => 'password123', 'password_confirmation' => 'password123',
        ])->assertRedirect(route('admin.users.index', ['tab' => 'merchants']));
    }

    public function test_the_sidebar_highlights_users_or_merchants_not_both(): void
    {
        $merchants = $this->get(route('admin.users.index', ['tab' => 'merchants']))->getContent();
        $this->assertMatchesRegularExpression('/tab=merchants"\s+class="sidebar-link[^"]*\sactive"/', $merchants);
        $this->assertDoesNotMatchRegularExpression('/tab=customers"\s+class="sidebar-link[^"]*\sactive"/', $merchants);
    }
}
