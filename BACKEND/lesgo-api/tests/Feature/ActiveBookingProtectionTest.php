<?php

namespace Tests\Feature;

use App\Events\OrderStatusUpdated;
use App\Jobs\AutoAssignDriverJob;
use App\Jobs\AutoCancelStaleOrdersJob;
use App\Jobs\NotifyDriverAssignedJob;
use App\Jobs\NotifyNearbyDriversNewOrderJob;
use App\Models\DriverLocation;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Partner;
use App\Models\Service;
use App\Models\User;
use App\Services\DriverAssignmentService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Queue;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/**
 * A rider's booking stays theirs until it is finished: a new booking must never
 * take its place, and nothing may hand the rider a second one meanwhile.
 */
class ActiveBookingProtectionTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();

        $connection = DB::connection();
        if ($connection->getDriverName() === 'sqlite') {
            // Some Windows SQLite builds omit optional SQL math functions.
            foreach (['acos' => 'acos', 'cos' => 'cos', 'sin' => 'sin', 'radians' => 'deg2rad'] as $sql => $php) {
                $connection->getPdo()->sqliteCreateFunction($sql, $php, 1);
            }
        }
    }

    public function test_a_new_booking_never_replaces_the_one_a_rider_is_travelling_to(): void
    {
        $rider = $this->rider();
        $current = $this->booking(['created_at' => now()->subMinutes(35)]);
        $this->accept($rider, $current)->assertOk();
        // Twelve minutes later the rider is still on the way, sending their position.
        $current->forceFill(['accepted_at' => now()->subMinutes(12)])->saveQuietly();
        $this->ping($rider);

        $this->artisan('orders:reassign-stale --timeout=10')->assertSuccessful();
        $incoming = $this->booking();
        $assigned = app(DriverAssignmentService::class)->autoAssignDriver($incoming);
        (new AutoCancelStaleOrdersJob)->handle();

        $this->assertSame('accepted', $current->fresh()->status);
        $this->assertSame($rider->driverProfile->id, $current->fresh()->driver_id);
        $this->assertNull($assigned);
        $this->assertNull($incoming->fresh()->driver_id);
    }

    // ── The stale sweep only takes a booking from a rider who is gone ─────────

    public function test_a_rider_waiting_still_at_the_store_keeps_the_booking(): void
    {
        // The app sends positions only when the phone moves, so a rider standing
        // at the counter goes quiet there while the app keeps calling the API.
        $rider = $this->rider(lastPingMinutesAgo: 25);
        $current = $this->heldBy($rider, ['accepted_at' => now()->subMinutes(20)]);
        $rider->createToken('phone')->accessToken->forceFill(['last_used_at' => now()->subMinute()])->save();

        $this->artisan('orders:reassign-stale --timeout=10')->assertSuccessful();

        $this->assertSame('accepted', $current->fresh()->status);
        $this->assertSame($rider->driverProfile->id, $current->fresh()->driver_id);
    }

    public function test_a_booking_whose_rider_lost_contact_goes_back_to_other_riders(): void
    {
        $rider = $this->rider();
        $current = $this->booking(['created_at' => now()->subMinutes(35)]);
        $this->accept($rider, $current)->assertOk();
        $this->loseContact($rider, $current);
        Queue::fake();

        $this->artisan('orders:reassign-stale --timeout=10')->assertSuccessful();

        $current->refresh();
        $this->assertSame('pending', $current->status);
        $this->assertNull($current->driver_id);
        $this->assertSame(1000.0, (float) $rider->wallet()->value('balance'), 'the hold is refunded');
        Queue::assertPushed(NotifyNearbyDriversNewOrderJob::class, 1);
        Queue::assertPushed(AutoAssignDriverJob::class, 1);
    }

    public function test_a_store_order_taken_from_a_lost_rider_stays_ready_for_pickup(): void
    {
        $rider = $this->rider(lastPingMinutesAgo: 25);
        $current = $this->heldBy($rider, [
            'partner_id' => Partner::factory()->create()->id,
            'accepted_at' => now()->subMinutes(20),
            'ready_for_pickup_at' => now()->subMinutes(15),
        ]);

        $this->artisan('orders:reassign-stale --timeout=10')->assertSuccessful();

        $this->assertSame('ready_for_pickup', $current->fresh()->status);
    }

    // ── A booking that loses its rider gets a full search, not a cancellation ─

    public function test_a_booking_the_rider_leaves_is_not_cancelled_for_its_age(): void
    {
        $rider = $this->rider();
        $order = $this->booking(['created_at' => now()->subMinutes(50)]);
        $this->accept($rider, $order)->assertOk();
        $this->setStatus($rider, $order, 'cancelled', ['cancel_reason' => 'Flat tyre'])->assertOk();

        (new AutoCancelStaleOrdersJob)->handle();
        $this->assertSame('pending', $order->fresh()->status);

        // Nobody took it within the usual 30 minutes: now it is really stale.
        $this->travel(31)->minutes();
        (new AutoCancelStaleOrdersJob)->handle();
        $this->assertSame('cancelled', $order->fresh()->status);
    }

    // ── Riders with a booking are left out of every way to get another ───────

    public static function activeStatuses(): array
    {
        return array_combine(
            $s = ['accepted', 'ready_for_pickup', 'driver_arrived_at_pickup', 'in_progress', 'picked_up'],
            array_map(fn ($status) => [$status], $s),
        );
    }

    #[DataProvider('activeStatuses')]
    public function test_a_rider_with_a_booking_gets_no_other(string $status): void
    {
        $rider = $this->rider();
        $current = $this->heldBy($rider, ['status' => $status]);
        $version = $current->fresh()->status_version;
        $incoming = $this->booking();

        $this->assertNull(app(DriverAssignmentService::class)->autoAssignDriver($incoming));
        (new NotifyNearbyDriversNewOrderJob($incoming))->handle();
        $this->assertDatabaseMissing('notifications', ['user_id' => $rider->id, 'type' => 'new_order_available']);
        $this->accept($rider, $incoming)->assertConflict();

        $this->assertNull($incoming->fresh()->driver_id);
        $this->assertSame($status, $current->fresh()->status);
        $this->assertSame($rider->driverProfile->id, $current->fresh()->driver_id);
        $this->assertSame($version, $current->fresh()->status_version, 'the held booking was not touched');
        $this->assertSame(1000.0, (float) $rider->wallet()->value('balance'));
    }

    public function test_two_bookings_at_once_give_the_only_rider_one(): void
    {
        $rider = $this->rider();
        [$first, $second] = [$this->booking(), $this->booking()];

        $service = app(DriverAssignmentService::class);
        $this->assertNotNull($service->autoAssignDriver($first));
        $this->assertNull($service->autoAssignDriver($second));

        $this->assertSame(1, $rider->driverProfile->orders()->active()->count());
        $this->assertSame('pending', $second->fresh()->status);
    }

    public function test_a_booking_taken_while_riders_are_being_ranked_blocks_the_assignment(): void
    {
        $rider = $this->rider();
        $other = $this->booking();
        $incoming = $this->booking();

        // The rider accepts another booking after the candidate query has run.
        $taken = false;
        User::retrieved(function (User $read) use ($rider, $other, &$taken) {
            if (! $taken && $read->id === $rider->id) {
                $taken = true;
                DB::table('orders')->where('id', $other->id)
                    ->update(['status' => 'accepted', 'driver_id' => $rider->driverProfile->id]);
            }
        });

        $this->assertNull(app(DriverAssignmentService::class)->autoAssignDriver($incoming));
        $this->assertTrue($taken);
        $this->assertNull($incoming->fresh()->driver_id);
        $this->assertSame('accepted', $other->fresh()->status);
    }

    // ── Free again once the booking is over ──────────────────────────────────

    #[DataProvider('terminalStatuses')]
    public function test_a_finished_booking_frees_an_available_rider(string $status): void
    {
        $rider = $this->rider();
        $this->heldBy($rider, ['status' => $status]);

        $this->assertSame($rider->id, app(DriverAssignmentService::class)->autoAssignDriver($this->booking())?->id);
    }

    public static function terminalStatuses(): array
    {
        return ['completed' => ['completed'], 'cancelled' => ['cancelled']];
    }

    public function test_a_finished_booking_does_not_put_an_off_duty_rider_back_to_work(): void
    {
        $rider = $this->rider();
        $this->heldBy($rider, ['status' => 'completed']);
        $rider->driverProfile->update(['is_available' => false]);

        $this->assertNull(app(DriverAssignmentService::class)->autoAssignDriver($this->booking()));
    }

    public function test_a_customer_cancelling_frees_the_rider_for_the_next_booking(): void
    {
        $rider = $this->rider();
        $order = $this->booking();
        $this->accept($rider, $order)->assertOk();
        $incoming = $this->booking();
        $this->assertNull(app(DriverAssignmentService::class)->autoAssignDriver($incoming));

        $this->setStatus($order->customer, $order, 'cancelled')->assertOk();

        $this->assertSame(1000.0, (float) $rider->wallet()->value('balance'));
        $this->assertSame($rider->id, app(DriverAssignmentService::class)->autoAssignDriver($incoming)?->id);
        $this->assertSame('cancelled', $order->fresh()->status);
    }

    // ── Repeats change nothing ───────────────────────────────────────────────

    public function test_repeating_an_accept_returns_the_booking_without_a_second_charge(): void
    {
        $rider = $this->rider();
        $order = $this->booking();
        $this->accept($rider, $order)->assertOk();
        $balance = (float) $rider->wallet()->value('balance');
        $version = $order->fresh()->status_version;

        $this->accept($rider, $order)->assertOk()
            ->assertJsonPath('data.id', $order->id)
            ->assertJsonPath('data.driver_id', $rider->driverProfile->id);

        $this->assertSame($balance, (float) $rider->wallet()->value('balance'));
        $this->assertSame($version, $order->fresh()->status_version);
        Queue::assertPushed(NotifyDriverAssignedJob::class, 1);
    }

    public function test_a_late_repeat_of_the_accept_does_not_move_the_booking_back(): void
    {
        $rider = $this->rider();
        $order = $this->heldBy($rider, ['status' => 'picked_up']);

        $this->accept($rider, $order)->assertOk()->assertJsonPath('data.status', 'picked_up');

        $this->assertSame('picked_up', $order->fresh()->status);
    }

    public function test_a_finished_booking_cannot_be_accepted_again(): void
    {
        $rider = $this->rider();
        $order = $this->heldBy($rider, ['status' => 'completed']);

        $this->accept($rider, $order)->assertForbidden();

        $this->assertSame('completed', $order->fresh()->status);
    }

    public function test_a_repeated_assignment_job_assigns_and_charges_once(): void
    {
        $this->rider();
        $this->rider();
        $order = $this->booking();

        for ($i = 0; $i < 3; $i++) {
            app()->call([new AutoAssignDriverJob($order), 'handle']);
        }

        $this->assertDatabaseCount('wallet_transactions', 1);
        Queue::assertPushed(NotifyDriverAssignedJob::class, 1);
        $this->assertSame('accepted', $order->fresh()->status);
    }

    // ── An admin cannot stack a second booking on a rider either ─────────────

    public function test_an_admin_cannot_reopen_a_booking_for_a_rider_who_has_another(): void
    {
        $rider = $this->rider();
        $old = $this->heldBy($rider, ['status' => 'completed']);
        $current = $this->heldBy($rider, ['status' => 'in_progress']);
        $admin = User::factory()->create(['role' => 'admin']);

        $this->setStatus($admin, $old, 'in_progress')->assertConflict();

        $this->assertSame('completed', $old->fresh()->status);
        $this->setStatus($admin, $current, 'picked_up')->assertOk();
    }

    // ── Everyone watching hears about it ─────────────────────────────────────

    public function test_losing_a_rider_is_announced_to_the_customer_and_that_rider_once(): void
    {
        $rider = $this->rider(lastPingMinutesAgo: 25);
        $order = $this->heldBy($rider, ['accepted_at' => now()->subMinutes(20)]);
        Event::fake([OrderStatusUpdated::class]);

        $this->artisan('orders:reassign-stale --timeout=10')->assertSuccessful();

        Event::assertDispatchedTimes(OrderStatusUpdated::class, 1);
        Event::assertDispatched(OrderStatusUpdated::class, function (OrderStatusUpdated $event) use ($order, $rider) {
            $channels = array_map(fn ($channel) => $channel->name, $event->broadcastOn());

            return $event->order->is($order) && $event->newStatus === 'pending'
                && in_array("private-user.{$order->customer_id}", $channels, true)
                && in_array("private-driver.{$rider->id}", $channels, true);
        });
    }

    public function test_an_incoming_booking_announces_nothing_about_the_held_one(): void
    {
        $rider = $this->rider();
        $current = $this->heldBy($rider, ['status' => 'in_progress']);
        Event::fake([OrderStatusUpdated::class]);

        $incoming = $this->booking();
        app(DriverAssignmentService::class)->autoAssignDriver($incoming);

        Event::assertNotDispatched(OrderStatusUpdated::class, fn ($event) => $event->order->is($current));
    }

    private function heldBy(User $rider, array $attributes = []): Order
    {
        return $this->booking($attributes + [
            'status' => 'accepted',
            'driver_id' => $rider->driverProfile->id,
            'accepted_at' => now(),
        ]);
    }

    /** Accepted twenty minutes ago; nothing heard from the phone since. */
    private function loseContact(User $rider, Order $order): void
    {
        $order->fresh()->forceFill(['accepted_at' => now()->subMinutes(20)])->saveQuietly();
        DriverLocation::where('driver_id', $rider->id)->update(['recorded_at' => now()->subMinutes(20)]);
    }

    private function setStatus(User $user, Order $order, string $status, array $extra = [])
    {
        return $this->actingAs($user, 'sanctum')
            ->patchJson("/api/v1/orders/{$order->id}/status", ['status' => $status] + $extra);
    }

    private function rider(int $lastPingMinutesAgo = 0): User
    {
        $rider = User::factory()->driver()->create();
        DriverProfile::factory()->create([
            'user_id' => $rider->id,
            'status' => 'active',
            'vehicle_type' => 'tricycle',
            'is_available' => true,
        ]);
        $rider->wallet()->create(['balance' => 1000, 'currency' => 'PHP']);
        $this->activatePartner($rider);
        $this->ping($rider, $lastPingMinutesAgo);

        return $rider->fresh(['driverProfile', 'wallet']);
    }

    private function ping(User $rider, int $minutesAgo = 0): void
    {
        DriverLocation::create([
            'driver_id' => $rider->id,
            'latitude' => 8.4542,
            'longitude' => 124.6319,
            'status' => 'online',
            'recorded_at' => now()->subMinutes($minutesAgo),
        ]);
    }

    private function booking(array $attributes = []): Order
    {
        return Order::factory()->create($attributes + [
            'service_id' => Service::factory()->create(['code' => 'LESGO'])->id,
            'pickup_lat' => 8.4542,
            'pickup_lng' => 124.6319,
            'vehicle_type' => 'tricycle',
            'estimated_fare' => 100,
        ]);
    }

    private function accept(User $rider, Order $order)
    {
        return $this->setStatus($rider, $order, 'accepted');
    }
}
