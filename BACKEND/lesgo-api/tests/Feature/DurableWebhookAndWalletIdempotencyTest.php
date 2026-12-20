<?php

namespace Tests\Feature;

use App\Jobs\ProcessPaymentWebhookEventJob;
use App\Models\PaymentWebhookEvent;
use App\Models\User;
use App\Models\Wallet;
use App\Models\WalletTopUp;
use App\Models\WalletTransaction;
use App\Services\WalletService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Queue;
use Tests\TestCase;

class DurableWebhookAndWalletIdempotencyTest extends TestCase
{
    use RefreshDatabase;

    private function pendingTopUp(string $reference): array
    {
        $user = User::factory()->create(['role' => 'customer']);
        $wallet = Wallet::factory()->create(['user_id' => $user->id, 'balance' => 0]);
        $topUp = WalletTopUp::create([
            'user_id' => $user->id,
            'wallet_id' => $wallet->id,
            'amount' => 200.00,
            'fee' => 6.00,
            'total_charged' => 206.00,
            'currency' => 'PHP',
            'status' => 'pending',
            'payment_method' => 'gcash',
            'provider' => 'xendit',
            'gateway_reference' => $reference,
            'external_id' => 'lespay-'.$reference,
        ]);

        return [$user, $wallet, $topUp];
    }

    private function deliver(array $payload)
    {
        config(['services.xendit.webhook_token' => 'test-callback-token']);

        return $this->postJson('/api/v1/webhooks/payments/xendit', $payload, ['X-CALLBACK-TOKEN' => 'test-callback-token']);
    }

    public function test_verified_webhook_is_stored_processed_and_credits_the_wallet_once(): void
    {
        [, $wallet] = $this->pendingTopUp('inv_durable_1');
        $payload = ['id' => 'inv_durable_1', 'status' => 'PAID'];

        $this->deliver($payload)->assertOk();

        $event = PaymentWebhookEvent::firstOrFail();
        $this->assertSame(PaymentWebhookEvent::STATUS_PROCESSED, $event->status);
        $this->assertSame(1, $event->attempts);
        $this->assertEquals(200.00, (float) $wallet->fresh()->balance);

        // Gateway redelivers the same event: acknowledged, not re-applied.
        $this->deliver($payload)->assertOk()->assertJsonPath('message', 'Webhook already processed');

        $this->assertSame(1, PaymentWebhookEvent::count());
        $this->assertEquals(200.00, (float) $wallet->fresh()->balance);
        $this->assertSame(1, WalletTransaction::where('wallet_id', $wallet->id)->where('type', 'credit')->count());
    }

    public function test_invalid_token_is_rejected_and_nothing_is_stored(): void
    {
        config(['services.xendit.webhook_token' => 'test-callback-token']);

        $this->postJson('/api/v1/webhooks/payments/xendit', ['id' => 'x', 'status' => 'PAID'], ['X-CALLBACK-TOKEN' => 'wrong'])
            ->assertStatus(400);

        $this->assertSame(0, PaymentWebhookEvent::count());
    }

    public function test_event_survives_when_no_worker_runs_and_the_sweeper_recovers_it(): void
    {
        [, $wallet] = $this->pendingTopUp('inv_durable_2');

        // Simulate a host whose queue worker is down: the job is queued but never executed.
        Queue::fake();
        $this->deliver(['id' => 'inv_durable_2', 'status' => 'PAID'])->assertOk();
        Queue::assertPushed(ProcessPaymentWebhookEventJob::class);

        $event = PaymentWebhookEvent::firstOrFail();
        $this->assertSame(PaymentWebhookEvent::STATUS_RECEIVED, $event->status);
        $this->assertEquals(0, (float) $wallet->fresh()->balance);

        // Worker is back / sweeper runs: pending events older than the threshold are re-dispatched.
        $event->forceFill(['updated_at' => now()->subMinutes(10)])->saveQuietly();
        $this->artisan('payments:retry-webhook-events')->assertSuccessful();
        Queue::assertPushed(ProcessPaymentWebhookEventJob::class, 2);

        // Actually run the job as a worker would.
        (new ProcessPaymentWebhookEventJob($event->id))->handle();

        $this->assertSame(PaymentWebhookEvent::STATUS_PROCESSED, $event->fresh()->status);
        $this->assertEquals(200.00, (float) $wallet->fresh()->balance);
    }

    public function test_running_the_same_event_job_twice_cannot_double_credit(): void
    {
        [, $wallet] = $this->pendingTopUp('inv_durable_3');
        Queue::fake();
        $this->deliver(['id' => 'inv_durable_3', 'status' => 'PAID'])->assertOk();
        $event = PaymentWebhookEvent::firstOrFail();

        (new ProcessPaymentWebhookEventJob($event->id))->handle();
        (new ProcessPaymentWebhookEventJob($event->id))->handle();

        $this->assertEquals(200.00, (float) $wallet->fresh()->balance);
        $this->assertSame(1, $event->fresh()->attempts);
    }

    public function test_event_identity_uses_the_provider_event_id_and_never_collapses_unrelated_events(): void
    {
        $payment = ['id' => 'pay_1', 'status' => 'PAID', 'event_type' => 'payment.paid'];

        // Same PayMongo event redelivered -> same key; a different event for the same payment -> different key.
        $this->assertSame(
            PaymentWebhookEvent::keyFor('paymongo', $payment, 'evt_A'),
            PaymentWebhookEvent::keyFor('paymongo', $payment, 'evt_A')
        );
        $this->assertNotSame(
            PaymentWebhookEvent::keyFor('paymongo', $payment, 'evt_A'),
            PaymentWebhookEvent::keyFor('paymongo', $payment, 'evt_B')
        );

        // Unrecognised payload shapes (no id/status/reference) fall back to the raw body, so two
        // different events can never share the empty-fields key.
        $this->assertNotSame(
            PaymentWebhookEvent::keyFor('xendit', ['data' => ['x' => 1]], null, '{"data":{"x":1}}'),
            PaymentWebhookEvent::keyFor('xendit', ['data' => ['x' => 2]], null, '{"data":{"x":2}}')
        );
    }

    public function test_wallet_credit_with_the_same_idempotency_key_is_rejected_by_the_database(): void
    {
        $user = User::factory()->create(['role' => 'driver']);
        $wallet = Wallet::factory()->create(['user_id' => $user->id, 'balance' => 0]);

        WalletService::credit($user, 50.00, 'Delivery fare for order #1', null, null, 'order-credit:1:'.$wallet->id.':abc');

        try {
            WalletService::credit($user, 50.00, 'Delivery fare for order #1', null, null, 'order-credit:1:'.$wallet->id.':abc');
            $this->fail('A duplicate idempotency key must be rejected.');
        } catch (\Illuminate\Database\UniqueConstraintViolationException) {
            // expected
        }

        // The failed duplicate rolled back its own balance change.
        $this->assertEquals(50.00, (float) $wallet->fresh()->balance);
        $this->assertSame(1, WalletTransaction::where('wallet_id', $wallet->id)->count());
    }
}
