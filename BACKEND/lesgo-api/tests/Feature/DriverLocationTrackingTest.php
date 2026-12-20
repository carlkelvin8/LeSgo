<?php

namespace Tests\Feature;

use App\Events\DriverLocationUpdated;
use App\Models\DriverLocation;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Service;
use App\Models\User;
use App\Services\RegistrationFeeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Event;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/**
 * A rider's location pings must be attached to their current delivery in EVERY active phase, so the
 * customer's realtime channel (order.{id}) keeps receiving the position. A status list that misses a
 * phase silently stops live tracking for that part of the trip.
 */
class DriverLocationTrackingTest extends TestCase
{
    use RefreshDatabase;

    #[DataProvider('activeDeliveryStatuses')]
    public function test_location_is_linked_to_the_order_in_every_active_phase(string $status): void
    {
        Event::fake([DriverLocationUpdated::class]);

        $user = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create(['user_id' => $user->id, 'status' => 'active', 'is_available' => true]);
        RegistrationFeeService::ensurePaymentRecord($user)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);
        $order = Order::factory()->create([
            'customer_id' => User::factory()->create(['role' => 'customer'])->id,
            'service_id' => Service::factory()->create(['code' => 'LESGO'])->id,
            'driver_id' => $profile->id,
            'status' => $status,
        ]);

        $this->actingAs($user, 'sanctum')
            ->patchJson("/api/v1/drivers/{$profile->id}/location", ['last_latitude' => 16.6, 'last_longitude' => 121.0])
            ->assertOk();

        $this->assertSame($order->id, DriverLocation::latest('id')->firstOrFail()->order_id, "not linked while {$status}");
        Event::assertDispatched(DriverLocationUpdated::class);
    }

    public static function activeDeliveryStatuses(): array
    {
        return [
            'accepted' => ['accepted'],
            'ready for pickup' => ['ready_for_pickup'],
            'arrived at pickup' => ['driver_arrived_at_pickup'],
            'picked up' => ['picked_up'],
            'in progress (the delivery leg)' => ['in_progress'],
        ];
    }

    public function test_finished_orders_do_not_capture_location_pings(): void
    {
        Event::fake([DriverLocationUpdated::class]);

        $user = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create(['user_id' => $user->id, 'status' => 'active', 'is_available' => true]);
        RegistrationFeeService::ensurePaymentRecord($user)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);
        Order::factory()->create([
            'customer_id' => User::factory()->create(['role' => 'customer'])->id,
            'service_id' => Service::factory()->create(['code' => 'LESGO'])->id,
            'driver_id' => $profile->id,
            'status' => 'completed',
        ]);

        $this->actingAs($user, 'sanctum')
            ->patchJson("/api/v1/drivers/{$profile->id}/location", ['last_latitude' => 16.6, 'last_longitude' => 121.0])
            ->assertOk();

        $this->assertNull(DriverLocation::latest('id')->firstOrFail()->order_id);
    }
}
