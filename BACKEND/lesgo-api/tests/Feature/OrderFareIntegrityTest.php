<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use App\Models\WalletTransaction;
use App\Services\RegistrationFeeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Queue;
use Tests\TestCase;

/**
 * Nobody can choose their own fare: not a customer who claims a shorter trip, and not a
 * rider who reports a longer one.
 */
class OrderFareIntegrityTest extends TestCase
{
    use RefreshDatabase;

    private const PICKUP = ['lat' => 18.5187555, 'lng' => 120.9991032];

    /** About 13.17 km from the pickup in a straight line. */
    private const FAR = ['lat' => 18.6, 'lng' => 121.09];

    private Service $lesgo;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        $this->lesgo = Service::factory()->create([
            'code' => 'LESGO', 'base_fare' => 40, 'per_km_rate' => 9.5, 'minimum_fare' => 40, 'is_active' => true,
        ]);
    }

    private function customer(float $balance = 1000.0): User
    {
        $user = User::factory()->create(['role' => 'customer']);
        Wallet::updateOrCreate(['user_id' => $user->id], ['balance' => $balance, 'currency' => 'PHP']);

        return $user;
    }

    /** @return array{0: User, 1: DriverProfile} */
    private function rider(): array
    {
        $user = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create([
            'user_id' => $user->id, 'status' => 'active', 'is_available' => true, 'package_tier' => 'advance',
        ]);
        RegistrationFeeService::ensurePaymentRecord($user)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);
        Wallet::updateOrCreate(['user_id' => $user->id], ['balance' => 1000, 'currency' => 'PHP']);

        return [$user, $profile];
    }

    private function balance(User $user): float
    {
        return (float) Wallet::where('user_id', $user->id)->value('balance');
    }

    private function payload(int $claimedDistance): array
    {
        return [
            'service_id' => $this->lesgo->id,
            'pickup' => ['address' => 'Pickup', 'contact_name' => 'A', 'contact_phone' => '+639170001001'] + self::PICKUP,
            'dropoff' => ['address' => 'Dropoff', 'contact_name' => 'B', 'contact_phone' => '+639170001002'] + self::FAR,
            'estimated_distance_m' => $claimedDistance,
            'payment_method' => 'wallet',
            'item_description' => 'Parcel',
        ];
    }

    private function paidOrder(DriverProfile $profile, array $attributes = []): Order
    {
        return Order::factory()->create(array_merge([
            'customer_id' => $this->customer()->id,
            'driver_id' => $profile->id,
            'service_id' => $this->lesgo->id,
            'status' => 'picked_up',
            'payment_method' => 'wallet',
            'payment_status' => 'paid',
            'estimated_distance_m' => 5200,
            'estimated_fare' => 60.90,
            'actual_fare' => null,
            'proof_images' => ['proof.jpg'],
            'pickup_lat' => 14.5995, 'pickup_lng' => 120.9842,
            'dropoff_lat' => 14.6095, 'dropoff_lng' => 120.9842,
        ], $attributes));
    }

    // ------------------------------------------------ the customer's distance

    public function test_an_order_cannot_be_priced_on_less_than_the_straight_line(): void
    {
        $response = $this->actingAs($this->customer(), 'sanctum')
            ->postJson('/api/v1/orders', $this->payload(1))
            ->assertCreated();

        $order = Order::findOrFail($response->json('data.id'));
        $this->assertGreaterThan(13000, $order->estimated_distance_m);
        $this->assertEqualsWithDelta(136.6, (float) $order->estimated_fare, 0.5);
    }

    public function test_the_quote_and_the_order_correct_a_short_distance_the_same_way(): void
    {
        $customer = $this->customer();
        $payload = $this->payload(1000);
        $quote = $this->actingAs($customer, 'sanctum')->postJson('/api/v1/orders/estimate', $payload)->assertOk();
        $order = $this->actingAs($customer, 'sanctum')->postJson('/api/v1/orders', $payload)->assertCreated();

        $this->assertGreaterThan(100, (float) $quote->json('data.estimated_fare'));
        $this->assertEqualsWithDelta(
            (float) $quote->json('data.estimated_fare'),
            (float) $order->json('data.estimated_fare'),
            0.01,
        );
    }

    public function test_a_real_road_distance_is_kept(): void
    {
        $response = $this->actingAs($this->customer(), 'sanctum')
            ->postJson('/api/v1/orders', $this->payload(16000))
            ->assertCreated();

        $this->assertSame(16000, $response->json('data.estimated_distance_m'));
        $this->assertSame('163.50', $response->json('data.estimated_fare'));
    }

    // --------------------------------------------------- the rider's distance

    public function test_a_rider_cannot_raise_the_fare_and_payout_above_the_quote(): void
    {
        [$rider, $profile] = $this->rider();
        $order = $this->paidOrder($profile);

        $this->actingAs($rider, 'sanctum')
            ->patchJson("/api/v1/orders/{$order->id}/status", ['actual_distance_m' => 30000])
            ->assertOk()
            ->assertJsonPath('data.actual_fare', '60.90');
        $this->patchJson("/api/v1/orders/{$order->id}/status", ['status' => 'completed'])->assertOk();

        $this->assertEqualsWithDelta(1060.90, $this->balance($rider), 0.001);
        $this->assertSame('48.72', $order->fresh()->driver_share);
    }

    public function test_reporting_the_distance_while_completing_cannot_raise_the_fare(): void
    {
        [$rider, $profile] = $this->rider();
        $order = $this->paidOrder($profile, ['payment_method' => 'cash', 'payment_status' => 'pending']);

        $this->actingAs($rider, 'sanctum')
            ->patchJson("/api/v1/orders/{$order->id}/status", ['status' => 'completed', 'actual_distance_m' => 30000])
            ->assertOk();

        $this->assertSame('60.90', $order->fresh()->actual_fare);
    }

    public function test_a_shorter_trip_reported_while_completing_lowers_fare_and_share_together(): void
    {
        [$rider, $profile] = $this->rider();
        $order = $this->paidOrder($profile, ['payment_method' => 'cash', 'payment_status' => 'pending']);

        $this->actingAs($rider, 'sanctum')
            ->patchJson("/api/v1/orders/{$order->id}/status", ['status' => 'completed', 'actual_distance_m' => 2000])
            ->assertOk();

        $order->refresh();
        $this->assertSame('40.00', $order->actual_fare);
        $this->assertSame('32.00', $order->driver_share);
    }

    public function test_a_rider_cannot_change_the_fare_of_a_finished_order(): void
    {
        [$rider, $profile] = $this->rider();
        foreach (['completed', 'cancelled'] as $status) {
            $order = $this->paidOrder($profile, ['status' => $status, 'actual_fare' => 60.90]);

            $this->actingAs($rider, 'sanctum')
                ->patchJson("/api/v1/orders/{$order->id}/status", ['actual_distance_m' => 1500])
                ->assertStatus(409);

            $this->assertSame('60.90', $order->fresh()->actual_fare);
        }
        $this->assertSame(0, WalletTransaction::count());
    }

    public function test_giving_up_a_booking_does_not_reprice_it_for_the_next_rider(): void
    {
        [$rider, $profile] = $this->rider();
        $order = $this->paidOrder($profile, ['status' => 'accepted']);

        $this->actingAs($rider, 'sanctum')
            ->patchJson("/api/v1/orders/{$order->id}/status", ['status' => 'cancelled', 'actual_distance_m' => 1500])
            ->assertOk();

        $order->refresh();
        $this->assertNull($order->driver_id);
        $this->assertNull($order->actual_fare);
        $this->assertNull($order->actual_distance_m);
    }

    public function test_a_distance_reported_before_the_pickup_is_refused(): void
    {
        [$rider, $profile] = $this->rider();
        foreach (['accepted', 'driver_arrived_at_pickup', 'in_progress'] as $status) {
            $order = $this->paidOrder($profile, ['status' => $status]);

            $this->actingAs($rider, 'sanctum')
                ->patchJson("/api/v1/orders/{$order->id}/status", ['actual_distance_m' => 1])
                ->assertStatus(409);

            $this->assertNull($order->fresh()->actual_fare);
            $order->update(['status' => 'cancelled']);
        }
    }

    public function test_the_next_rider_gets_the_quoted_fare_whatever_was_reported_before(): void
    {
        [$first, $profile] = $this->rider();
        [$second] = $this->rider();
        // Repriced for the first rider's trip, for example by an admin.
        $order = $this->paidOrder($profile, [
            'status' => 'accepted', 'payment_method' => 'cash', 'payment_status' => 'pending',
            'actual_fare' => 40, 'actual_distance_m' => 1111,
        ]);
        $url = "/api/v1/orders/{$order->id}/status";

        $this->actingAs($first, 'sanctum')->patchJson($url, ['status' => 'cancelled'])->assertOk();
        $this->assertNull($order->fresh()->actual_fare);
        $this->assertNull($order->fresh()->actual_distance_m);

        $this->actingAs($second, 'sanctum');
        foreach (['accepted', 'picked_up', 'completed'] as $status) {
            $this->patchJson($url, ['status' => $status])->assertOk();
        }
        $this->assertSame('48.72', $order->fresh()->driver_share);
    }
}
