<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\Order;
use App\Models\OrderTrackingEvent;
use App\Models\User;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\Str;
use Illuminate\Testing\TestResponse;
use PHPUnit\Framework\Attributes\DataProvider;
use Tests\TestCase;

/** The signed route the admin panel uses: it can change an order's status and nothing else. */
class AdminPanelOrderStatusRouteTest extends TestCase
{
    private const SECRET = 'test-only-panel-secret-0123456789abcdef';

    private User $admin;

    private Order $order;

    protected function setUp(): void
    {
        parent::setUp();
        Queue::fake();
        config(['services.admin_panel.secret' => self::SECRET]);
        $this->admin = User::factory()->create(['role' => 'admin', 'is_active' => true]);
        $this->order = Order::factory()->create([
            'driver_id' => DriverProfile::factory()->create()->id,
            'status' => 'accepted',
        ]);
    }

    public function test_a_signed_request_changes_the_status_as_that_admin(): void
    {
        $this->send(['status' => 'cancelled', 'cancel_reason' => 'Store closed'])
            ->assertOk()->assertJsonPath('success', true);

        $order = $this->order->fresh();
        $this->assertSame(['cancelled', 'Store closed'], [$order->status, $order->cancel_reason]);
        $this->assertSame($this->admin->id, OrderTrackingEvent::where('order_id', $order->id)->sole()->user_id);
    }

    /** The same example is checked in the panel's OrderStatusThroughApiTest, so the two cannot drift apart. */
    public function test_the_panels_signature_is_accepted(): void
    {
        $this->travelTo('2026-12-27 08:00:00');
        User::factory()->create(['id' => 77, 'role' => 'admin']);
        Order::factory()->create(['id' => 4242]);

        $this->call('PATCH', '/api/v1/internal/orders/4242/status', server: [
            'CONTENT_TYPE' => 'application/json',
            'HTTP_X_PANEL_TIMESTAMP' => '1798358400',
            'HTTP_X_PANEL_NONCE' => '11111111-2222-4333-8444-555555555555',
            'HTTP_X_PANEL_SIGNATURE' => '990ca43559675e25455467cce6c91e03cb6c6ef36133a246c8adf39ab7e4a389',
        ], content: '{"admin_id":77,"status":"cancelled","cancel_reason":"Store closed"}')->assertOk();
    }

    #[DataProvider('forgeries')]
    public function test_a_request_that_is_not_exactly_what_was_signed_is_refused(array $change): void
    {
        $this->assertRefused($this->send(['status' => 'cancelled', 'cancel_reason' => 'x'], $change));
    }

    public static function forgeries(): array
    {
        return [
            'no signature' => [['signature' => null]],
            'wrong signature' => [['signature' => str_repeat('a', 64)]],
            'signed with another secret' => [['secret' => 'another-secret-0123456789abcdef01234567']],
            'body changed' => [['sentBody' => '{"admin_id":1,"status":"completed"}']],
            'another order' => [['signedPath' => '/api/v1/internal/orders/999999/status']],
            'too old' => [['timestamp' => -61]],
            'from the future' => [['timestamp' => 61]],
            'no nonce' => [['nonce' => '']],
        ];
    }

    public function test_a_captured_request_cannot_be_sent_again(): void
    {
        $nonce = (string) Str::uuid();
        $this->send(['status' => 'in_progress'], ['nonce' => $nonce])->assertOk();

        $this->send(['status' => 'in_progress'], ['nonce' => $nonce])->assertUnauthorized();
    }

    #[DataProvider('unusableSecrets')]
    public function test_the_route_is_closed_until_a_real_secret_is_set(?string $secret): void
    {
        config(['services.admin_panel.secret' => $secret]);

        $this->assertRefused($this->send(['status' => 'in_progress'], ['secret' => (string) $secret]));
    }

    public static function unusableSecrets(): array
    {
        return ['unset' => [null], 'empty' => [''], 'too short' => ['short']];
    }

    public function test_the_named_person_must_be_an_active_admin(): void
    {
        $people = [
            User::factory()->create(['role' => 'customer']),
            User::factory()->create(['role' => 'admin', 'is_active' => false]),
        ];
        foreach ($people as $person) {
            $this->send(['admin_id' => $person->id, 'status' => 'in_progress'])->assertForbidden();
        }
        $this->send(['admin_id' => 999999, 'status' => 'in_progress'])->assertForbidden();
        $this->send(['admin_id' => null, 'status' => 'in_progress'])->assertForbidden();

        $this->assertSame('accepted', $this->order->fresh()->status);
    }

    public function test_only_the_status_can_be_changed(): void
    {
        $this->send(['status' => 'in_progress', 'payment_status' => 'paid', 'actual_distance_m' => 5000])->assertOk();

        $order = $this->order->fresh();
        $this->assertSame('in_progress', $order->status);
        $this->assertSame('pending', $order->payment_status);
        $this->assertNull($order->actual_distance_m);
    }

    public function test_the_input_is_validated(): void
    {
        $this->send([])->assertUnprocessable();
        $this->send(['status' => 'accepted'])->assertUnprocessable();
        $this->send(['status' => 'cancelled'])->assertUnprocessable();
        $this->send(['status' => 'cancelled', 'cancel_reason' => str_repeat('x', 256)])->assertUnprocessable();

        $this->assertSame('accepted', $this->order->fresh()->status);
    }

    public function test_the_order_rules_apply_here_too(): void
    {
        $this->send(['status' => 'pending'])->assertConflict()->assertJsonPath('success', false);

        $this->assertSame('accepted', $this->order->fresh()->status);
    }

    public function test_an_unknown_order_is_only_reported_to_a_signed_caller(): void
    {
        $this->order->id = 999999;

        $this->send(['status' => 'in_progress'], ['signature' => null])->assertUnauthorized();
        $this->send(['status' => 'in_progress'])->assertNotFound();
    }

    private function assertRefused(TestResponse $response): void
    {
        $response->assertUnauthorized();
        $this->assertSame('accepted', $this->order->fresh()->status);
    }

    /** Sends what the panel sends; $change breaks one part of it. */
    private function send(array $data, array $change = []): TestResponse
    {
        $path = "/api/v1/internal/orders/{$this->order->id}/status";
        $body = json_encode($data + ['admin_id' => $this->admin->id]);
        $timestamp = (string) (now()->timestamp + ($change['timestamp'] ?? 0));
        $nonce = $change['nonce'] ?? (string) Str::uuid();
        $signature = hash_hmac('sha256', implode("\n", [
            'v1', 'PATCH', $change['signedPath'] ?? $path, $timestamp, $nonce, $body,
        ]), $change['secret'] ?? self::SECRET);
        if (array_key_exists('signature', $change)) {
            $signature = $change['signature'];
        }

        return $this->call('PATCH', $path, server: array_filter([
            'CONTENT_TYPE' => 'application/json',
            'HTTP_ACCEPT' => 'application/json',
            'HTTP_X_PANEL_TIMESTAMP' => $timestamp,
            'HTTP_X_PANEL_NONCE' => $nonce,
            'HTTP_X_PANEL_SIGNATURE' => $signature,
        ], fn ($value) => $value !== null), content: $change['sentBody'] ?? $body);
    }
}
