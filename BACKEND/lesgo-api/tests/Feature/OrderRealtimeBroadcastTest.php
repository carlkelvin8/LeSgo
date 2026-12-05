<?php

namespace Tests\Feature;

use App\Events\OrderPoolChanged;
use App\Events\OrderStatusUpdated;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Partner;
use App\Models\User;
use Illuminate\Contracts\Broadcasting\Broadcaster;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Broadcast;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Event;
use RuntimeException;
use Tests\TestCase;

class OrderRealtimeBroadcastTest extends TestCase
{
    use RefreshDatabase;

    private function order(array $attributes = []): Order
    {
        return Order::factory()->create($attributes);
    }

    private function fake(): void
    {
        Event::fake([OrderStatusUpdated::class, OrderPoolChanged::class]);
    }

    private function channels(object $event): array
    {
        return array_map(fn ($channel) => $channel->name, $event->broadcastOn());
    }

    public function test_order_events_do_not_wait_for_a_queue_worker(): void
    {
        $this->assertTrue(is_subclass_of(OrderStatusUpdated::class, ShouldBroadcastNow::class));
        $this->assertTrue(is_subclass_of(OrderPoolChanged::class, ShouldBroadcastNow::class));
    }

    public function test_a_status_change_reaches_the_customer_the_order_and_the_store(): void
    {
        $partner = Partner::factory()->create();
        $order = $this->order(['partner_id' => $partner->id, 'status' => 'pending']);
        $this->fake();

        $order->update(['status' => 'searching_driver']);

        Event::assertDispatchedTimes(OrderStatusUpdated::class, 1);
        Event::assertDispatched(OrderStatusUpdated::class, function (OrderStatusUpdated $event) use ($order, $partner) {
            $channels = $this->channels($event);

            return $event->previousStatus === 'pending'
                && $event->newStatus === 'searching_driver'
                && in_array("private-user.{$order->customer_id}", $channels, true)
                && in_array("private-order.{$order->id}", $channels, true)
                && in_array("private-orders.partner.{$partner->id}", $channels, true);
        });
    }

    public function test_the_payload_carries_a_version_and_no_addresses_or_contact_details(): void
    {
        $order = $this->order(['status' => 'pending']);
        $before = (int) $order->fresh()->status_version;
        $this->fake();

        $order->update(['status' => 'cancelled']);

        Event::assertDispatched(OrderStatusUpdated::class, function (OrderStatusUpdated $event) use ($before) {
            $payload = $event->broadcastWith();

            return $payload['order_id'] === $event->order->id
                && $payload['new_status'] === 'cancelled'
                && $payload['status_version'] > $before
                && ! array_key_exists('pickup_address', $payload['order'])
                && ! array_key_exists('dropoff_address', $payload['order']);
        });
    }

    public function test_nothing_is_sent_until_the_transaction_commits(): void
    {
        $order = $this->order(['status' => 'pending']);
        $this->fake();

        DB::transaction(function () use ($order) {
            $order->update(['status' => 'searching_driver']);

            Event::assertNotDispatched(OrderStatusUpdated::class);
        });

        Event::assertDispatchedTimes(OrderStatusUpdated::class, 1);
    }

    public function test_a_rolled_back_change_is_never_announced(): void
    {
        $order = $this->order(['status' => 'pending']);
        $this->fake();

        try {
            DB::transaction(function () use ($order) {
                $order->update(['status' => 'searching_driver']);

                throw new RuntimeException('payment failed');
            });
        } catch (RuntimeException) {
        }

        Event::assertNotDispatched(OrderStatusUpdated::class);
        Event::assertNotDispatched(OrderPoolChanged::class);
    }

    public function test_several_saves_in_one_transaction_send_only_the_final_state(): void
    {
        $order = $this->order(['status' => 'pending']);
        $this->fake();

        DB::transaction(function () use ($order) {
            $order->update(['status' => 'searching_driver']);
            $order->update(['status' => 'ready_for_pickup']);
        });

        Event::assertDispatchedTimes(OrderStatusUpdated::class, 1);
        Event::assertDispatched(OrderStatusUpdated::class, fn ($event) => $event->newStatus === 'ready_for_pickup');
    }

    public function test_an_unrelated_edit_sends_nothing(): void
    {
        $order = $this->order(['status' => 'pending']);
        $version = $order->fresh()->status_version;
        $this->fake();

        $order->update(['notes' => 'Ring the bell']);

        Event::assertNotDispatched(OrderStatusUpdated::class);
        Event::assertNotDispatched(OrderPoolChanged::class);
        $this->assertSame($version, $order->fresh()->status_version);
    }

    public function test_the_merchant_marking_food_ready_while_a_rider_waits_is_announced(): void
    {
        $order = $this->order(['status' => 'driver_arrived_at_pickup']);
        $this->fake();

        $order->update(['ready_for_pickup_at' => now()]);

        Event::assertDispatched(OrderStatusUpdated::class, fn ($event) => $event->order->ready_for_pickup_at !== null);
    }

    public function test_a_rider_who_loses_the_order_is_told_and_the_pool_gets_it_back(): void
    {
        $rider = User::factory()->create(['role' => 'driver']);
        $profile = DriverProfile::factory()->create(['user_id' => $rider->id]);
        $order = $this->order(['status' => 'accepted', 'driver_id' => $profile->id, 'payment_method' => 'cash']);
        $this->fake();

        $order->update(['status' => 'pending', 'driver_id' => null]);

        Event::assertDispatched(OrderStatusUpdated::class, fn ($event) => in_array("private-driver.{$rider->id}", $this->channels($event), true));
        Event::assertDispatched(OrderPoolChanged::class, fn ($event) => $event->broadcastWith()['available'] === true);
    }

    public function test_a_new_order_is_announced_to_the_store_and_to_nearby_riders(): void
    {
        $partner = Partner::factory()->create();
        $this->fake();

        $order = $this->order(['partner_id' => $partner->id, 'status' => 'pending', 'payment_method' => 'cash']);

        Event::assertDispatched(OrderStatusUpdated::class, fn ($event) => in_array("private-orders.partner.{$partner->id}", $this->channels($event), true));
        Event::assertDispatched(OrderPoolChanged::class, function (OrderPoolChanged $event) use ($order) {
            $payload = $event->broadcastWith();

            return $this->channels($event) === ['private-drivers.nearby']
                && $payload['order_id'] === $order->id
                && array_keys($payload) === ['order_id', 'status', 'available', 'status_version'];
        });
    }

    public function test_a_taken_order_leaves_the_pool(): void
    {
        $profile = DriverProfile::factory()->create();
        $order = $this->order(['status' => 'pending', 'payment_method' => 'cash']);
        $this->fake();

        $order->update(['status' => 'accepted', 'driver_id' => $profile->id]);

        Event::assertDispatched(OrderPoolChanged::class, fn ($event) => $event->broadcastWith()['available'] === false);
    }

    public function test_a_broken_websocket_server_does_not_fail_the_order_change(): void
    {
        $order = $this->order(['status' => 'pending']);
        Broadcast::extend('broken', fn () => new class implements Broadcaster
        {
            public function auth($request) {}

            public function validAuthenticationResponse($request, $result) {}

            public function broadcast(array $channels, $event, array $payload = [])
            {
                throw new RuntimeException('Reverb is down');
            }
        });
        config(['broadcasting.default' => 'broken', 'broadcasting.connections.broken' => ['driver' => 'broken']]);

        DB::transaction(fn () => $order->update(['status' => 'searching_driver']));

        $this->assertSame('searching_driver', $order->fresh()->status);
    }

    public function test_accepting_through_the_api_announces_the_change_once(): void
    {
        $order = $this->order(['status' => 'pending', 'payment_method' => 'cash']);
        $admin = User::factory()->create(['role' => 'admin']);
        $this->fake();

        $this->actingAs($admin, 'sanctum')
            ->patchJson("/api/v1/orders/{$order->id}/status", ['status' => 'searching_driver'])
            ->assertOk();

        Event::assertDispatchedTimes(OrderStatusUpdated::class, 1);
    }
}
