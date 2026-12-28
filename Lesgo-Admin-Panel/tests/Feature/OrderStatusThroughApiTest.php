<?php

namespace Tests\Feature;

use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

class OrderStatusThroughApiTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        $this->actingAs(User::factory()->create(['role' => 'admin', 'admin_role' => 'super_admin', 'is_active' => true]));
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
        // The API, not the panel, changes the row and records who did it.
        $this->assertSame('accepted', $order->fresh()->status);
        $this->assertDatabaseMissing('order_tracking_events', ['order_id' => $order->id]);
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
