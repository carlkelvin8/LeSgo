<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

/**
 * An admin's status change must not leave a rider with two bookings, or a booking nobody can work on.
 * The API decides that (its AdminOrderStatusTest and ActiveBookingProtectionTest); the panel must obey.
 */
class OrderStatusRiderConflictTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        config(['services.lesgo_api.base_url' => 'https://api.test/api']);
        $this->actingAs(User::factory()->create(['role' => 'admin', 'admin_role' => 'super_admin', 'is_active' => true]));
    }

    public function test_a_change_the_api_refuses_leaves_the_order_and_its_timeline_alone(): void
    {
        Http::fake(['*' => Http::response(['success' => false, 'message' => "This order's rider already has another active booking."], 409)]);
        $order = Order::factory()->create(['driver_id' => DriverProfile::factory()->create()->id, 'status' => 'completed']);

        $this->patch(route('admin.orders.status', $order), ['status' => 'in_progress'])
            ->assertSessionHasErrors(['status' => "Not changed: This order's rider already has another active booking."]);

        $this->assertSame('completed', $order->fresh()->status);
        $this->assertDatabaseMissing('order_tracking_events', ['order_id' => $order->id]);
    }

    public function test_the_arrived_status_is_the_one_the_apps_know(): void
    {
        Http::fake(['*' => Http::response(['success' => true])]);
        $order = Order::factory()->create(['driver_id' => DriverProfile::factory()->create()->id, 'status' => 'accepted']);

        $this->get(route('admin.orders.show', $order))->assertOk()
            ->assertSee('value="driver_arrived_at_pickup"', false)
            ->assertDontSee('value="driver_arrived"', false);
        $this->patch(route('admin.orders.status', $order), ['status' => 'driver_arrived'])->assertSessionHasErrors('status');
        $this->patch(route('admin.orders.status', $order), ['status' => 'driver_arrived_at_pickup'])->assertSessionHas('success');
    }
}
