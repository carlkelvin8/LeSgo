<?php

namespace Tests\Feature;

use App\Http\Requests\StoreOrderRequest;
use App\Models\Service;
use App\Models\User;
use Tests\TestCase;

class OrderAddressValidationTest extends TestCase
{
    public function test_serialized_objects_are_rejected_before_creating_a_booking(): void
    {
        $user = User::factory()->create(['role' => 'customer']);
        $this->actingAs($user, 'sanctum')->postJson('/api/v1/orders', [
            'service_id' => Service::factory()->create()->id,
            'pickup' => ['address' => "Instance of 'LocationAddress'", 'lat' => 14.8, 'lng' => 121.0],
            'dropoff' => ['address' => "Instance of 'LocationAddress'", 'lat' => 14.9, 'lng' => 121.1],
        ])->assertUnprocessable()->assertJsonValidationErrors(['pickup.address', 'dropoff.address']);
        $this->assertDatabaseCount('orders', 0);
    }
}
