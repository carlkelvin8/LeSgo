<?php

namespace Tests\Feature;

use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

/** The lines on a receipt are the ones the customer paid, and they add up. */
class OrderReceiptTest extends TestCase
{
    use RefreshDatabase;

    private function order(string $code, array $attributes, array $items = []): Order
    {
        $order = Order::factory()->create([
            'service_id' => Service::factory()->create(['code' => $code, 'is_active' => true])->id,
            'customer_id' => User::factory()->create(['role' => 'customer'])->id,
            'pickup_address' => 'Claveria Public Market',
            'dropoff_address' => 'Taggat Norte',
            'status' => 'completed',
            'payment_method' => 'cash',
            'payment_status' => 'paid',
            ...$attributes,
        ]);
        foreach ($items as $item) {
            $order->lesbuyItems()->create($item);
        }

        return $order;
    }

    private function receipt(Order $order): array
    {
        return $this->actingAs($order->customer, 'sanctum')
            ->getJson("/api/v1/orders/{$order->id}/receipt")
            ->assertOk()
            ->json('data');
    }

    public function test_a_food_receipt_lists_items_fees_and_discount(): void
    {
        $receipt = $this->receipt($this->order('LESEAT', [
            'estimated_fare' => 75, 'actual_fare' => 75, 'discount_amount' => 20,
            'fare_breakdown' => ['base_fare' => 40, 'distance_fare' => 20, 'service_fee' => 15, 'weight_surcharge' => 0, 'total' => 75],
        ], [
            ['name' => 'Pancit', 'quantity' => 2, 'estimated_price' => 100],
            ['name' => 'Rice', 'quantity' => 1, 'estimated_price' => 20, 'actual_price' => 25],
        ]));

        $this->assertSame('Claveria Public Market', $receipt['pickup']);
        $this->assertSame('Taggat Norte', $receipt['dropoff']);
        $this->assertSame('paid', $receipt['payment_status']);
        $this->assertEquals([
            'base_fare' => 40, 'distance_fare' => 20, 'service_fee' => 15, 'weight_surcharge' => 0,
            'delivery_fee' => 75, 'items_total' => 225, 'discount' => 20, 'total_amount' => 280,
        ], $receipt['breakdown']);
        $this->assertEquals([100, 25], array_column($receipt['items'], 'price'));
    }

    public function test_a_ride_receipt_uses_the_ride_base_fare(): void
    {
        $receipt = $this->receipt($this->order('LESRIDE', [
            'estimated_fare' => 90, 'actual_fare' => null, 'discount_amount' => 0,
            'fare_breakdown' => ['base_fare' => 60, 'distance_fare' => 30, 'total' => 90],
        ]));

        $this->assertEquals(60, $receipt['breakdown']['base_fare']);
        $this->assertEquals(30, $receipt['breakdown']['distance_fare']);
        $this->assertEquals(90, $receipt['breakdown']['total_amount']);
    }

    public function test_the_lines_still_add_up_when_the_final_fare_differs(): void
    {
        $receipt = $this->receipt($this->order('LESGO', [
            'estimated_fare' => 60, 'actual_fare' => 50, 'discount_amount' => 0,
            'fare_breakdown' => ['base_fare' => 40, 'distance_fare' => 20, 'total' => 60],
        ]));

        $lines = $receipt['breakdown'];
        $this->assertEquals(50, $lines['total_amount']);
        $this->assertEquals(50, $lines['base_fare'] + $lines['distance_fare'] + $lines['service_fee'] + $lines['weight_surcharge']);
    }

    public function test_another_customer_cannot_read_it(): void
    {
        $order = $this->order('LESGO', ['estimated_fare' => 40]);

        $this->actingAs(User::factory()->create(['role' => 'customer']), 'sanctum')
            ->getJson("/api/v1/orders/{$order->id}/receipt")
            ->assertForbidden();
    }
}
