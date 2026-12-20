<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Tests\TestCase;

class ReassignStaleOrdersRaceTest extends TestCase
{
    use RefreshDatabase;

    public function test_a_rider_who_moves_on_while_the_sweep_runs_keeps_the_order(): void
    {
        $profile = DriverProfile::factory()->create();
        $order = Order::factory()->create([
            'status' => 'accepted',
            'driver_id' => $profile->id,
            'accepted_at' => now()->subMinutes(30),
        ]);

        // The rider starts the trip right after the sweep has read the order.
        $moved = false;
        Order::retrieved(function (Order $read) use ($order, &$moved) {
            if (! $moved && $read->id === $order->id) {
                $moved = true;
                DB::table('orders')->where('id', $order->id)->update(['status' => 'in_progress']);
            }
        });

        $this->artisan('orders:reassign-stale')->assertSuccessful();

        $this->assertSame('in_progress', $order->fresh()->status);
        $this->assertSame($profile->id, (int) $order->fresh()->driver_id);
    }

    public function test_an_order_that_is_still_stale_is_still_reassigned(): void
    {
        $profile = DriverProfile::factory()->create();
        $order = Order::factory()->create([
            'status' => 'accepted',
            'driver_id' => $profile->id,
            'accepted_at' => now()->subMinutes(30),
        ]);

        $this->artisan('orders:reassign-stale')->assertSuccessful();

        $this->assertSame('pending', $order->fresh()->status);
        $this->assertNull($order->fresh()->driver_id);
    }
}
