<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\Partner;
use App\Models\PartnerStaff;
use App\Models\User;
use App\Services\RegistrationFeeService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Tests\TestCase;

class RealtimeChannelAuthorizationTest extends TestCase
{
    use RefreshDatabase;

    protected function setUp(): void
    {
        parent::setUp();

        // The test default is the null broadcaster, which authorises nothing.
        config([
            'broadcasting.default' => 'reverb',
            'broadcasting.connections.reverb.key' => 'test-key',
            'broadcasting.connections.reverb.secret' => 'test-secret',
            'broadcasting.connections.reverb.app_id' => 'test-app',
            'broadcasting.connections.reverb.options.host' => '127.0.0.1',
        ]);
        require base_path('routes/channels.php');
    }

    /** Riders and merchants without a settled registration are refused before any channel rule. */
    private function activate(User $user): void
    {
        RegistrationFeeService::ensurePaymentRecord($user)->update([
            'payment_status' => 'waived', 'waived_at' => now(), 'application_status' => 'approved', 'is_active' => true,
        ]);
    }

    private function subscribe(?User $user, string $channel)
    {
        if ($user) {
            $this->actingAs($user, 'sanctum');
        }

        return $this->postJson('/api/v1/broadcasting/auth', [
            'socket_id' => '123.456',
            'channel_name' => $channel,
        ]);
    }

    private function store(): array
    {
        $owner = User::factory()->create(['role' => 'partner_admin']);

        $partner = Partner::factory()->create(['user_id' => $owner->id, 'status' => 'active']);
        $this->activate($owner);

        return [$owner, $partner];
    }

    private function staff(Partner $partner, bool $active = true): User
    {
        $staff = User::factory()->create(['role' => 'partner_staff']);
        PartnerStaff::create(['partner_id' => $partner->id, 'user_id' => $staff->id, 'role' => 'cook', 'is_active' => $active]);

        return $staff;
    }

    private function rider(string $status = 'active'): array
    {
        $user = User::factory()->create(['role' => 'driver']);

        $profile = DriverProfile::factory()->create(['user_id' => $user->id, 'status' => $status]);
        $this->activate($user);

        return [$user, $profile];
    }

    public function test_a_guest_cannot_subscribe(): void
    {
        $this->subscribe(null, 'private-drivers.nearby')->assertUnauthorized();
    }

    public function test_the_store_owner_and_active_staff_hear_their_own_store_only(): void
    {
        [$owner, $partner] = $this->store();
        [, $other] = $this->store();
        $staff = $this->staff($partner);
        $former = $this->staff($partner, active: false);

        $this->subscribe($owner, "private-orders.partner.{$partner->id}")->assertOk()->assertJsonStructure(['auth']);
        $this->subscribe($staff, "private-orders.partner.{$partner->id}")->assertOk();
        $this->subscribe($staff, "private-orders.partner.{$other->id}")->assertForbidden();
        $this->subscribe($former, "private-orders.partner.{$partner->id}")->assertForbidden();
    }

    public function test_an_order_channel_is_limited_to_the_people_on_that_order(): void
    {
        [$riderUser, $profile] = $this->rider();
        [$strangerRider] = $this->rider();
        $customer = User::factory()->create(['role' => 'customer']);
        $stranger = User::factory()->create(['role' => 'customer']);
        $order = Order::factory()->create(['customer_id' => $customer->id, 'driver_id' => $profile->id, 'status' => 'accepted']);

        $this->subscribe($customer, "private-order.{$order->id}")->assertOk();
        $this->subscribe($riderUser, "private-order.{$order->id}")->assertOk();
        $this->subscribe($stranger, "private-order.{$order->id}")->assertForbidden();
        $this->subscribe($strangerRider, "private-order.{$order->id}")->assertForbidden();
        $this->subscribe($stranger, "private-user.{$customer->id}")->assertForbidden();
        $this->subscribe($strangerRider, "private-driver.{$riderUser->id}")->assertForbidden();
    }

    public function test_only_active_riders_hear_the_open_bookings_pool(): void
    {
        [$active] = $this->rider();
        [$pending] = $this->rider('pending');
        $customer = User::factory()->create(['role' => 'customer']);

        $this->subscribe($active, 'private-drivers.nearby')->assertOk();
        $this->subscribe($pending, 'private-drivers.nearby')->assertForbidden();
        $this->subscribe($customer, 'private-drivers.nearby')->assertForbidden();
    }
}
