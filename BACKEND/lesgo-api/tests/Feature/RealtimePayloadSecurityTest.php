<?php

namespace Tests\Feature;

use App\Events\DriverLocationUpdated;
use App\Events\OrderDriverAssigned;
use App\Models\DriverLocation;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Services\RegistrationFeeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Event;
use Tests\TestCase;

/** What leaves the server over live channels, and who may put it there. */
class RealtimePayloadSecurityTest extends TestCase
{
    use RefreshDatabase;

    private function rider(): array
    {
        $user = User::factory()->create(['role' => 'driver', 'phone_number' => '09171234567']);
        $profile = DriverProfile::factory()->create(['user_id' => $user->id, 'status' => 'active', 'is_available' => true]);
        RegistrationFeeService::ensurePaymentRecord($user)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);

        return [$user, $profile];
    }

    private function order(?DriverProfile $driver, string $status = 'accepted'): Order
    {
        return Order::factory()->create([
            'customer_id' => User::factory()->create(['role' => 'customer'])->id,
            'service_id' => Service::factory()->create()->id,
            'driver_id' => $driver?->id,
            'status' => $status,
        ]);
    }

    private function channels(object $event): array
    {
        return array_map(fn ($channel) => $channel->name, $event->broadcastOn());
    }

    private function ping(User $user, DriverProfile $profile, Order $order)
    {
        return $this->actingAs($user, 'sanctum')->postJson('/api/v1/tracking/driver/location', [
            'driver_id' => $profile->id,
            'latitude' => 16.6,
            'longitude' => 121.0,
            'order_id' => $order->id,
        ])->assertCreated();
    }

    public function test_a_rider_cannot_put_their_position_on_someone_elses_order(): void
    {
        Event::fake([DriverLocationUpdated::class]);
        [$user, $profile] = $this->rider();
        [, $other] = $this->rider();
        $foreign = $this->order($other);

        $this->ping($user, $profile, $foreign);

        $this->assertNull(DriverLocation::latest('id')->firstOrFail()->order_id);
        Event::assertDispatched(DriverLocationUpdated::class, function ($event) use ($foreign) {
            $channels = $this->channels($event);

            return ! in_array("private-order.{$foreign->id}", $channels, true)
                && ! in_array("private-user.{$foreign->customer_id}", $channels, true);
        });
        $this->assertDatabaseMissing('realtime_notifications', ['user_id' => $foreign->customer_id, 'type' => 'driver_location']);
    }

    public function test_a_rider_position_on_their_own_delivery_reaches_that_customer(): void
    {
        Event::fake([DriverLocationUpdated::class]);
        [$user, $profile] = $this->rider();
        $order = $this->order($profile, 'picked_up');

        $this->ping($user, $profile, $order);

        $this->assertSame($order->id, DriverLocation::latest('id')->firstOrFail()->order_id);
        Event::assertDispatched(
            DriverLocationUpdated::class,
            fn ($event) => in_array("private-user.{$order->customer_id}", $this->channels($event), true),
        );
    }

    public function test_rider_positions_are_not_shared_with_other_riders(): void
    {
        [$user, $profile] = $this->rider();
        $order = $this->order($profile);
        $location = DriverLocation::create([
            'driver_id' => $user->id, 'order_id' => $order->id, 'latitude' => 16.6, 'longitude' => 121.0,
            'status' => 'online', 'recorded_at' => now(),
        ]);

        $this->assertNotContains(
            'private-drivers.nearby',
            $this->channels(new DriverLocationUpdated($location, $user, $order->id)),
        );
    }

    public function test_the_assignment_event_carries_no_addresses_or_phone_numbers(): void
    {
        [$user, $profile] = $this->rider();
        $order = $this->order($profile);

        $payload = json_encode((new OrderDriverAssigned($order, $user))->broadcastWith());

        $this->assertStringNotContainsString($user->phone_number, $payload);
        $this->assertStringNotContainsString('pickup_address', $payload);
        $this->assertStringNotContainsString('dropoff_address', $payload);
        $this->assertStringContainsString('"order_id":'.$order->id, $payload);
    }
}
