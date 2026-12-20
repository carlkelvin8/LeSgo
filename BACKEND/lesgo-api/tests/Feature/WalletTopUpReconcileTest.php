<?php

namespace Tests\Feature;

use App\Jobs\ProcessPaymentWebhookJob;
use App\Models\Partner;
use App\Models\User;
use App\Models\Wallet;
use App\Models\WalletTopUp;
use App\Models\WalletTransaction;
use App\Services\RegistrationFeeService;
use Illuminate\Support\Facades\Http;
use Tests\TestCase;

/**
 * A merchant paid a LesPay top-up at PayMongo but the wallet was never
 * credited: the merchant app did not confirm the checkout and the webhook
 * could not match a payment.paid event. These cover the ways it now settles.
 */
class WalletTopUpReconcileTest extends TestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        config(['services.paymongo.secret_key' => 'sk_test_reconcile']);
    }

    private function merchant(): User
    {
        $owner = User::factory()->create(['role' => 'partner_admin']);
        Partner::factory()->create(['user_id' => $owner->id, 'status' => 'active']);

        RegistrationFeeService::ensurePaymentRecord($owner)->update([
            'payment_status' => 'waived',
            'waived_at' => now(),
            'application_status' => 'approved',
            'is_active' => true,
        ]);

        return $owner;
    }

    private function pendingTopUp(User $user, string $checkoutId = 'cs_merchant_1', float $amount = 500): WalletTopUp
    {
        $wallet = Wallet::firstOrCreate(['user_id' => $user->id], ['currency' => 'PHP']);

        $topUp = WalletTopUp::create([
            'user_id' => $user->id,
            'wallet_id' => $wallet->id,
            'amount' => $amount,
            'fee' => round($amount * 0.03, 2),
            'total_charged' => round($amount * 1.03, 2),
            'currency' => 'PHP',
            'status' => 'pending',
            'payment_method' => 'paymongo',
            'provider' => 'paymongo',
            'gateway_reference' => $checkoutId,
            'external_id' => 'lespay-topup-'.$user->id.'-'.$checkoutId,
        ]);
        // The sweep skips checkouts younger than a minute.
        $topUp->forceFill(['created_at' => now()->subMinutes(5)])->saveQuietly();

        return $topUp;
    }

    private function fakeCheckout(string $checkoutId, string $paymentStatus, int $centavos, string $sessionStatus = 'active'): void
    {
        Http::fake([
            "api.paymongo.com/v1/checkout_sessions/{$checkoutId}" => Http::response([
                'data' => [
                    'id' => $checkoutId,
                    'attributes' => [
                        'status' => $sessionStatus,
                        'currency' => 'PHP',
                        'line_items' => [['amount' => $centavos, 'quantity' => 1]],
                        'payments' => $paymentStatus === 'none' ? [] : [
                            ['id' => 'pay_1', 'attributes' => ['status' => $paymentStatus]],
                        ],
                    ],
                ],
            ]),
        ]);
    }

    public function test_opening_the_merchant_wallet_credits_a_paid_but_pending_top_up_once(): void
    {
        $owner = $this->merchant();
        $topUp = $this->pendingTopUp($owner);
        $this->fakeCheckout('cs_merchant_1', 'paid', 51500);

        $this->actingAs($owner, 'sanctum');
        $this->getJson('/api/v1/wallets/my/wallet')->assertOk()->assertJsonPath('data.balance', '500.00');
        $this->getJson('/api/v1/wallets/my/wallet')->assertOk()->assertJsonPath('data.balance', '500.00');

        $this->getJson('/api/v1/wallets/my/transactions')
            ->assertOk()
            ->assertJsonCount(1, 'data')
            ->assertJsonPath('data.0.type', 'credit')
            ->assertJsonPath('data.0.amount', 500);

        $this->assertSame('paid', $topUp->fresh()->status);
        $this->assertSame(1, WalletTransaction::count());
        $this->assertDatabaseHas('notifications', ['user_id' => $owner->id, 'type' => 'wallet.topup']);
        // Second open is within the one-minute throttle: no second gateway call.
        Http::assertSentCount(1);
    }

    public function test_unpaid_checkout_stays_pending_and_expired_checkout_is_marked_failed(): void
    {
        $owner = $this->merchant();
        $unpaid = $this->pendingTopUp($owner, 'cs_unpaid');
        $expired = $this->pendingTopUp($owner, 'cs_expired');

        Http::fake([
            'api.paymongo.com/v1/checkout_sessions/cs_unpaid' => Http::response(['data' => ['id' => 'cs_unpaid', 'attributes' => [
                'status' => 'active', 'line_items' => [['amount' => 51500, 'quantity' => 1]], 'payments' => [],
            ]]]),
            'api.paymongo.com/v1/checkout_sessions/cs_expired' => Http::response(['data' => ['id' => 'cs_expired', 'attributes' => [
                'status' => 'expired', 'line_items' => [['amount' => 51500, 'quantity' => 1]], 'payments' => [],
            ]]]),
        ]);

        $this->artisan('wallets:reconcile-topups')->assertSuccessful();

        $this->assertSame('pending', $unpaid->fresh()->status);
        $this->assertSame('failed', $expired->fresh()->status);
        $this->assertSame(0.0, (float) Wallet::where('user_id', $owner->id)->value('balance'));
    }

    public function test_paid_amount_that_does_not_match_the_top_up_is_not_credited(): void
    {
        $owner = $this->merchant();
        $topUp = $this->pendingTopUp($owner);
        $this->fakeCheckout('cs_merchant_1', 'paid', 100);

        $this->artisan('wallets:reconcile-topups')->assertSuccessful();

        $this->assertSame('pending', $topUp->fresh()->status);
        $this->assertSame(0, WalletTransaction::count());
    }

    public function test_scheduled_sweep_credits_paid_top_ups(): void
    {
        $owner = $this->merchant();
        $topUp = $this->pendingTopUp($owner);
        $this->fakeCheckout('cs_merchant_1', 'paid', 51500);

        $this->artisan('wallets:reconcile-topups')->assertSuccessful();
        $this->artisan('wallets:reconcile-topups')->assertSuccessful();

        $this->assertSame('paid', $topUp->fresh()->status);
        $this->assertSame(500.0, (float) Wallet::where('user_id', $owner->id)->value('balance'));
        $this->assertSame(1, WalletTransaction::count());
    }

    public function test_payment_paid_webhook_is_matched_to_the_top_up_through_the_payment_metadata(): void
    {
        $owner = $this->merchant();
        $topUp = $this->pendingTopUp($owner);

        Http::fake([
            'api.paymongo.com/v1/payments/pay_abc' => Http::response(['data' => ['id' => 'pay_abc', 'attributes' => [
                'status' => 'paid',
                'amount' => 51500,
                'currency' => 'PHP',
                'metadata' => ['external_id' => $topUp->external_id],
            ]]]),
        ]);

        $payload = [
            'id' => 'pay_abc',
            'status' => 'PAID',
            'external_id' => null,
            'reference' => 'pay_abc',
            'provider' => 'paymongo',
            'event_type' => 'payment.paid',
            'amount' => 515.0,
            'currency' => 'PHP',
            'payment_ids' => [],
        ];

        ProcessPaymentWebhookJob::dispatchSync('paymongo', $payload);
        ProcessPaymentWebhookJob::dispatchSync('paymongo', $payload);

        $this->assertSame('paid', $topUp->fresh()->status);
        $this->assertSame(500.0, (float) Wallet::where('user_id', $owner->id)->value('balance'));
        $this->assertSame(1, WalletTransaction::count());
    }
}
