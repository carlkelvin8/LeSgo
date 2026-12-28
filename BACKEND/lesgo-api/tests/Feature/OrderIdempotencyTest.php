<?php

namespace Tests\Feature;

use App\Jobs\SendOrderConfirmationJob;
use App\Models\Order;
use App\Models\Payment;
use App\Models\Service;
use App\Models\User;
use App\Models\Wallet;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\Facades\Schema;
use Tests\TestCase;

/**
 * A booking whose reply got lost is sent again by the app with the same Idempotency-Key.
 * That must give back the first booking, never a second one or a second wallet charge.
 */
class OrderIdempotencyTest extends TestCase
{
    use RefreshDatabase;

    private const KEY = 'book-3f1c2a9e-77aa-4b1b-9d11-0a1b2c3d4e5f';

    private Service $service;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        $this->service = Service::factory()->create([
            'code' => 'LESGO', 'base_fare' => 40, 'per_km_rate' => 9.5, 'minimum_fare' => 40, 'is_active' => true,
        ]);
    }

    private function customer(): User
    {
        $user = User::factory()->create(['role' => 'customer']);
        Wallet::updateOrCreate(['user_id' => $user->id], ['balance' => 1000, 'currency' => 'PHP']);

        return $user;
    }

    private function payload(array $overrides = []): array
    {
        return array_merge([
            'service_id' => $this->service->id,
            'pickup' => ['address' => 'P', 'lat' => 14.5995, 'lng' => 120.9842, 'contact_name' => 'A', 'contact_phone' => '+639170001001'],
            'dropoff' => ['address' => 'D', 'lat' => 14.6095, 'lng' => 120.9842, 'contact_name' => 'B', 'contact_phone' => '+639170001002'],
            'estimated_distance_m' => 2000,
            'payment_method' => 'wallet',
            'item_description' => 'Parcel',
        ], $overrides);
    }

    private function book(User $customer, ?string $key, array $overrides = [])
    {
        return $this->actingAs($customer, 'sanctum')->postJson(
            '/api/v1/orders',
            $this->payload($overrides),
            $key === null ? [] : ['Idempotency-Key' => $key],
        );
    }

    public function test_a_repeated_booking_returns_the_first_one_and_charges_once(): void
    {
        $customer = $this->customer();
        $first = $this->book($customer, self::KEY)->assertCreated();
        $second = $this->book($customer, self::KEY)->assertCreated()->assertHeader('Idempotency-Replayed', 'true');

        $this->assertSame($first->json('data.id'), $second->json('data.id'));
        $this->assertSame(1, Order::count());
        $this->assertSame(1, Payment::count());
        $this->assertEqualsWithDelta(960.0, (float) Wallet::where('user_id', $customer->id)->value('balance'), 0.001);
        Queue::assertPushed(SendOrderConfirmationJob::class, 1);
    }

    public function test_a_repeat_still_works_after_the_service_was_switched_off(): void
    {
        $customer = $this->customer();
        $first = $this->book($customer, self::KEY)->assertCreated();
        $this->service->update(['is_active' => false]);

        $this->assertSame($first->json('data.id'), $this->book($customer, self::KEY)->assertCreated()->json('data.id'));
    }

    public function test_the_same_key_with_a_different_booking_is_refused(): void
    {
        $customer = $this->customer();
        $this->book($customer, self::KEY)->assertCreated();

        $this->book($customer, self::KEY, ['estimated_distance_m' => 9000])->assertStatus(422);
        $this->assertSame(1, Order::count());
    }

    public function test_two_customers_can_use_the_same_key(): void
    {
        $this->book($this->customer(), self::KEY)->assertCreated();
        $this->book($this->customer(), self::KEY)->assertCreated()->assertHeaderMissing('Idempotency-Replayed');
        $this->assertSame(2, Order::count());
    }

    public function test_a_refused_booking_does_not_use_up_its_key(): void
    {
        $customer = $this->customer();
        Wallet::where('user_id', $customer->id)->update(['balance' => 0]);
        $this->book($customer, self::KEY)->assertStatus(422);
        Wallet::where('user_id', $customer->id)->update(['balance' => 500]);

        $this->book($customer, self::KEY)->assertCreated();
        $this->assertSame(1, Order::count());
    }

    public function test_older_apps_without_a_key_can_still_book_twice(): void
    {
        $customer = $this->customer();
        $this->book($customer, null)->assertCreated();
        $this->book($customer, null)->assertCreated();
        $this->assertSame(2, Order::count());
    }

    public function test_a_malformed_key_is_refused(): void
    {
        foreach (['short', str_repeat('x', 101), "bad key with spaces"] as $key) {
            $this->book($this->customer(), $key)->assertStatus(422);
        }
        $this->assertSame(0, Order::count());
    }

    public function test_the_key_is_not_shown_in_the_response(): void
    {
        $data = $this->book($this->customer(), self::KEY)->assertCreated()->json('data');

        $this->assertArrayNotHasKey('idempotency_key', $data);
        $this->assertArrayNotHasKey('idempotency_hash', $data);
    }

    public function test_a_repeated_reorder_returns_the_first_copy(): void
    {
        $customer = $this->customer();
        $id = $this->book($customer, null)->assertCreated()->json('data.id');
        Order::whereKey($id)->update(['status' => 'completed']);

        $first = $this->postJson("/api/v1/orders/{$id}/reorder", [], ['Idempotency-Key' => self::KEY])->assertCreated();
        $second = $this->postJson("/api/v1/orders/{$id}/reorder", [], ['Idempotency-Key' => self::KEY])->assertCreated();

        $this->assertSame($first->json('data.id'), $second->json('data.id'));
        $this->assertSame(2, Order::count());
    }

    public function test_the_database_itself_refuses_a_second_order_with_the_key(): void
    {
        $indexes = collect(Schema::getIndexes('orders'));

        $this->assertTrue($indexes->contains(
            fn (array $index) => $index['unique'] && $index['columns'] === ['customer_id', 'idempotency_key'],
        ));
    }
}
