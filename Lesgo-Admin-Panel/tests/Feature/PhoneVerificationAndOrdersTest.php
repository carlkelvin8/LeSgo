<?php

namespace Tests\Feature;

use App\Models\LesbuyItem;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

class PhoneVerificationAndOrdersTest extends TestCase
{
    use RefreshDatabase;

    private User $admin;

    protected function setUp(): void
    {
        parent::setUp();

        $this->admin = User::factory()->create(['role' => 'admin', 'is_active' => true]);
        $this->actingAs($this->admin);
    }

    public function test_admin_can_verify_a_phone_number_and_it_is_audited(): void
    {
        $user = User::factory()->create(['role' => 'customer', 'phone_number' => '+639171234567']);
        $this->assertNull($user->phone_verified_at);

        $this->get(route('admin.users.show', $user))->assertOk()
            ->assertSee('Unverified')->assertSee('Verify phone number');

        $this->post(route('admin.users.verify-phone', $user))->assertRedirect();

        $this->assertNotNull($user->fresh()->phone_verified_at);
        $this->assertDatabaseHas('audit_logs', [
            'action' => 'verify_phone',
            'resource_id' => $user->id,
            'user_id' => $this->admin->id,
        ]);
        $this->get(route('admin.users.show', $user))->assertSee('Verified')->assertDontSee('Verify phone number');
    }

    public function test_user_without_a_phone_cannot_be_marked_verified(): void
    {
        $user = User::factory()->create(['role' => 'customer', 'phone_number' => null]);

        $this->post(route('admin.users.verify-phone', $user))->assertSessionHasErrors('user');
        $this->assertNull($user->fresh()->phone_verified_at);
    }

    public function test_changing_the_number_clears_its_verification(): void
    {
        $user = User::factory()->create(['role' => 'customer', 'phone_number' => '+639171234567']);
        $user->forceFill(['phone_verified_at' => now()])->save();

        $this->put(route('admin.users.update', $user), [
            'name' => $user->name,
            'email' => $user->email,
            'phone_number' => '+639189999999',
            'role' => 'customer',
            'is_active' => 1,
        ])->assertRedirect();

        $fresh = $user->fresh();
        $this->assertSame('+639189999999', $fresh->phone_number);
        $this->assertNull($fresh->phone_verified_at);
    }

    public function test_orders_list_shows_what_the_payment_really_is_and_the_full_total(): void
    {
        $customer = User::factory()->create(['role' => 'customer', 'name' => 'Maria Santos']);
        $service = Service::query()->first() ?? Service::forceCreate(['name' => 'LesEat', 'code' => 'LESEAT', 'is_active' => true]);
        $make = fn (array $a) => Order::forceCreate(array_merge([
            'customer_id' => $customer->id, 'service_id' => $service->id, 'estimated_fare' => 100,
            'pickup_address' => 'A', 'dropoff_address' => 'B', 'discount_amount' => 0,
        ], $a));

        $make(['status' => 'cancelled', 'payment_method' => 'cash', 'payment_status' => 'failed']);
        $make(['status' => 'searching_driver', 'payment_method' => 'cash', 'payment_status' => 'pending']);
        $withItems = $make(['status' => 'driver_arrived_at_pickup', 'payment_method' => 'wallet', 'payment_status' => 'paid']);
        LesbuyItem::forceCreate(['order_id' => $withItems->id, 'name' => 'Meal', 'quantity' => 2, 'estimated_price' => 150, 'status' => 'pending']);

        $this->get(route('admin.orders.index'))->assertOk()
            ->assertSee('Not collected')
            ->assertSee('Cash on delivery')
            ->assertSee('Rider at pickup')
            ->assertSee('Searching rider')
            ->assertSee('₱400.00', false)
            ->assertSee('All statuses');
    }

    public function test_order_search_by_name_or_number_works(): void
    {
        $customer = User::factory()->create(['role' => 'customer', 'name' => 'Maria Santos']);
        $other = User::factory()->create(['role' => 'customer', 'name' => 'Pedro Reyes']);
        $service = Service::query()->first() ?? Service::forceCreate(['name' => 'LesEat', 'code' => 'LESEAT', 'is_active' => true]);
        $order = Order::forceCreate(['customer_id' => $customer->id, 'service_id' => $service->id, 'status' => 'pending', 'payment_status' => 'pending', 'estimated_fare' => 50]);
        $otherOrder = Order::forceCreate(['customer_id' => $other->id, 'service_id' => $service->id, 'status' => 'pending', 'payment_status' => 'pending', 'estimated_fare' => 50]);

        $this->get(route('admin.orders.index', ['search' => 'maria']))->assertOk()
            ->assertSee('Maria Santos')->assertDontSee('Pedro Reyes');

        $this->get(route('admin.orders.index', ['search' => '#'.$otherOrder->id]))->assertOk()
            ->assertSee('Pedro Reyes')->assertDontSee('Maria Santos');
    }

    private function apiOrder(string $status = 'accepted'): Order
    {
        $customer = User::factory()->create(['role' => 'customer']);
        $service = Service::query()->first() ?? Service::forceCreate(['name' => 'LesEat', 'code' => 'LESEAT', 'is_active' => true]);

        return Order::forceCreate(['customer_id' => $customer->id, 'service_id' => $service->id, 'status' => $status, 'payment_status' => 'pending', 'estimated_fare' => 50]);
    }

    public function test_admin_status_options_match_the_api(): void
    {
        config(['services.lesgo_api.base_url' => 'https://api.test/api']);
        Http::fake(['api.test/*' => Http::response(['success' => true])]);
        $order = $this->apiOrder();

        $this->patch(route('admin.orders.status', $order), ['status' => 'driver_arrived'])
            ->assertSessionHasErrors('status');
        Http::assertNothingSent();
    }

    public function test_status_change_goes_through_the_api_with_a_single_use_admin_token(): void
    {
        config(['services.lesgo_api.base_url' => 'https://api.test/api']);
        Http::fake(['api.test/*' => Http::response(['success' => true])]);
        $order = $this->apiOrder();

        $this->patch(route('admin.orders.status', $order), ['status' => 'cancelled', 'cancel_reason' => 'Customer asked'])
            ->assertRedirect(route('admin.orders.show', $order))
            ->assertSessionHas('success');

        Http::assertSent(function ($request) use ($order) {
            return $request->method() === 'PATCH'
                && $request->url() === 'https://api.test/api/v1/orders/'.$order->id.'/status'
                && $request['status'] === 'cancelled'
                && $request['cancel_reason'] === 'Customer asked'
                && str_starts_with($request->header('Authorization')[0] ?? '', 'Bearer ');
        });
        // The token only lived for that one request.
        $this->assertDatabaseCount('personal_access_tokens', 0);
        // The API, not the panel, changes the row; the panel records who did it.
        $this->assertSame('accepted', $order->fresh()->status);
        $this->assertDatabaseHas('order_tracking_events', ['order_id' => $order->id, 'event_type' => 'order_status_changed']);
    }

    public function test_api_refusal_is_shown_and_nothing_is_recorded(): void
    {
        config(['services.lesgo_api.base_url' => 'https://api.test/api']);
        Http::fake(['api.test/*' => Http::response(['success' => false, 'message' => 'Upload delivery proof first.'], 422)]);
        $order = $this->apiOrder('picked_up');

        $this->patch(route('admin.orders.status', $order), ['status' => 'completed'])
            ->assertSessionHasErrors(['status' => 'Not changed: Upload delivery proof first.']);

        $this->assertSame('picked_up', $order->fresh()->status);
        $this->assertDatabaseCount('personal_access_tokens', 0);
        $this->assertDatabaseMissing('order_tracking_events', ['order_id' => $order->id]);
    }

    public function test_without_the_api_url_status_changes_are_refused(): void
    {
        config(['services.lesgo_api.base_url' => '']);
        $order = $this->apiOrder();

        $this->patch(route('admin.orders.status', $order), ['status' => 'cancelled', 'cancel_reason' => 'x'])
            ->assertSessionHasErrors('status');
        $this->assertSame('accepted', $order->fresh()->status);
    }
}
