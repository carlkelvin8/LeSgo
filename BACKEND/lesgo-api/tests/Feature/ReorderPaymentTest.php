<?php

namespace Tests\Feature;

use App\Jobs\NotifyMerchantNewOrderJob;
use App\Jobs\NotifyNearbyDriversNewOrderJob;
use App\Models\MenuCategory;
use App\Models\MenuItem;
use App\Models\Order;
use App\Models\Partner;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Queue;
use Laravel\Sanctum\Sanctum;
use Tests\TestCase;

/** A reorder must be paid for and announced exactly like a new order. */
class ReorderPaymentTest extends TestCase
{
    use RefreshDatabase;

    private User $customer;

    private Service $lesgo;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        $this->customer = User::factory()->create(['role' => 'customer']);
        $this->wallet(1000);
        $this->lesgo = Service::factory()->create(['code' => 'LESGO']);
        Sanctum::actingAs($this->customer);
    }

    private function wallet(float $balance): void
    {
        Wallet::updateOrCreate(['user_id' => $this->customer->id], ['balance' => $balance, 'currency' => 'PHP']);
    }

    private function balance(): float
    {
        return (float) Wallet::where('user_id', $this->customer->id)->value('balance');
    }

    private function past(array $extra = []): Order
    {
        return Order::factory()->create(array_merge([
            'customer_id' => $this->customer->id, 'service_id' => $this->lesgo->id, 'partner_id' => null,
            'status' => 'completed', 'payment_method' => 'wallet', 'payment_status' => 'paid',
            'estimated_fare' => 80, 'meta' => ['discount' => 30, 'grand_total' => 50],
        ], $extra));
    }

    public function test_a_wallet_reorder_is_charged_and_sent_to_riders(): void
    {
        $response = $this->postJson("/api/v1/orders/{$this->past()->id}/reorder")
            ->assertCreated()
            ->assertJsonPath('data.payment_status', 'paid')
            ->assertJsonPath('data.meta.discount', 0)
            ->assertJsonPath('data.meta.grand_total', 80);

        $this->assertEqualsWithDelta(920.0, $this->balance(), 0.001);
        $this->assertDatabaseHas('payments', ['order_id' => $response->json('data.id'), 'status' => 'paid', 'amount' => 80]);
        Queue::assertPushed(NotifyNearbyDriversNewOrderJob::class);
    }

    public function test_a_wallet_reorder_without_balance_creates_nothing(): void
    {
        $order = $this->past();
        $this->wallet(10);

        $this->postJson("/api/v1/orders/{$order->id}/reorder")->assertStatus(422);

        $this->assertSame(1, Order::count());
        $this->assertEqualsWithDelta(10.0, $this->balance(), 0.001);
        $this->assertDatabaseCount('payments', 0);
    }

    public function test_an_online_payment_order_is_not_copied_unpaid(): void
    {
        $order = $this->past(['payment_method' => 'xendit']);

        $this->postJson("/api/v1/orders/{$order->id}/reorder")->assertStatus(422);
        $this->assertSame(1, Order::count());
    }

    public function test_a_closed_store_cannot_be_reordered_from(): void
    {
        $partner = Partner::factory()->create(['is_open' => false]);

        $this->postJson("/api/v1/orders/{$this->past(['partner_id' => $partner->id])->id}/reorder")
            ->assertStatus(422);
        $this->assertSame(1, Order::count());
    }

    public function test_a_food_reorder_uses_only_current_menu_prices_and_alerts_the_store(): void
    {
        $leseat = Service::factory()->create(['code' => 'LESEAT']);
        $partner = Partner::factory()->create(['is_open' => true]);
        $category = MenuCategory::create(['partner_id' => $partner->id, 'name' => 'Meals']);
        $item = MenuItem::create(['partner_id' => $partner->id, 'menu_category_id' => $category->id, 'name' => 'Chicken', 'price' => 100, 'is_available' => true]);
        $order = $this->past(['service_id' => $leseat->id, 'partner_id' => $partner->id]);
        $order->lesbuyItems()->create(['menu_item_id' => $item->id, 'name' => 'Chicken', 'quantity' => 2, 'estimated_price' => 100, 'status' => 'pending']);

        $item->update(['price' => 120]);
        $this->postJson("/api/v1/orders/{$order->id}/reorder")->assertStatus(409);
        $item->update(['price' => 100, 'is_available' => false]);
        $this->postJson("/api/v1/orders/{$order->id}/reorder")->assertStatus(422);
        $this->assertSame(1, Order::count());

        $item->update(['is_available' => true]);
        $this->postJson("/api/v1/orders/{$order->id}/reorder")->assertCreated()->assertJsonPath('data.meta.grand_total', 280);

        $this->assertEqualsWithDelta(720.0, $this->balance(), 0.001);
        Queue::assertPushed(NotifyMerchantNewOrderJob::class);
    }

    public function test_a_reorder_starts_without_the_payouts_and_rider_records_of_the_old_order(): void
    {
        $rider = User::factory()->driver()->create();
        Wallet::updateOrCreate(['user_id' => $rider->id], ['balance' => 470, 'currency' => 'PHP']);
        $old = $this->past(['completed_at' => now()->subDay(), 'meta' => [
            'special_instructions' => 'Ring the bell',
            'driver_wallet_charged_amount' => 30, 'driver_wallet_charged_driver_id' => $rider->id,
            'driver_wallet_charged_transaction_id' => 5, 'driver_wallet_refunded' => false,
            'merchant_settled' => true, 'driver_settled' => true, 'driver_hold_adjusted' => true,
            'rider_releases' => [['driver_id' => 1]], 'rider_customer_rating' => 2,
        ]]);

        $id = $this->postJson("/api/v1/orders/{$old->id}/reorder")->assertCreated()->json('data.id');

        $this->assertEqualsCanonicalizing(
            ['special_instructions', 'reordered_from_order_id', 'subtotal', 'delivery_fee', 'discount', 'grand_total', 'total'],
            array_keys(Order::find($id)->meta),
        );

        $this->patchJson("/api/v1/orders/{$id}/status", ['status' => 'cancelled'])->assertOk();
        $this->assertEqualsWithDelta(470.0, (float) Wallet::where('user_id', $rider->id)->value('balance'), 0.001);
        $this->assertEqualsWithDelta(1000.0, $this->balance(), 0.001);
    }

    public function test_an_earlier_reorder_that_copied_the_payout_marks_can_still_be_cancelled(): void
    {
        $copy = $this->past(['status' => 'pending', 'driver_id' => null, 'completed_at' => null,
            'meta' => ['reordered_from_order_id' => 1, 'merchant_settled' => true, 'driver_settled' => true]]);

        $this->patchJson("/api/v1/orders/{$copy->id}/status", ['status' => 'cancelled'])->assertOk();

        $this->assertSame('cancelled', $copy->fresh()->status);
    }
}
