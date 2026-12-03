<?php

namespace Tests\Feature;

use App\Models\Order;
use App\Models\Partner;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class MerchantOrderVisibilityTest extends TestCase
{
    use RefreshDatabase;

    public function test_legacy_partner_owner_receives_only_its_restaurant_orders(): void
    {
        $owner = User::factory()->create(['role' => 'partner']);
        $partner = Partner::factory()->create(['user_id' => $owner->id]);
        $own = Order::factory()->create(['partner_id' => $partner->id, 'status' => 'pending']);
        $other = Order::factory()->create(['partner_id' => Partner::factory()->create()->id]);

        $this->activatePartner($owner);
        $this->actingAs($owner, 'sanctum');
        $this->getJson('/api/v1/orders?per_page=100')
            ->assertOk()
            ->assertJsonPath('meta.total', 1)
            ->assertJsonPath('data.0.id', $own->id);
        $this->getJson('/api/v1/orders/'.$own->id)->assertOk();
        $this->getJson('/api/v1/orders/'.$other->id)->assertForbidden();
        $this->patchJson('/api/v1/orders/'.$other->id.'/status', ['status' => 'cancelled'])
            ->assertForbidden();
    }

    public function test_legacy_role_without_a_linked_store_receives_no_orders(): void
    {
        $owner = User::factory()->create(['role' => 'partner']);
        Order::factory()->create(['partner_id' => Partner::factory()->create()->id]);
        $this->actingAs($owner, 'sanctum');
        $this->getJson('/api/v1/orders')->assertOk()->assertJsonPath('meta.total', 0);
    }

    public function test_legacy_merchant_can_confirm_and_prepare_its_own_order(): void
    {
        \Illuminate\Support\Facades\Queue::fake();
        $owner = User::factory()->create(['role' => 'partner']);
        $partner = Partner::factory()->create(['user_id' => $owner->id]);
        $order = Order::factory()->create(['partner_id' => $partner->id, 'status' => 'pending']);
        $this->activatePartner($owner);
        $this->actingAs($owner, 'sanctum');

        $this->patchJson('/api/v1/orders/'.$order->id.'/status', ['status' => 'searching_driver'])
            ->assertOk()->assertJsonPath('data.status', 'searching_driver');
        $this->patchJson('/api/v1/orders/'.$order->id.'/status', ['status' => 'ready_for_pickup'])
            ->assertOk()->assertJsonPath('data.status', 'ready_for_pickup');
    }
}
