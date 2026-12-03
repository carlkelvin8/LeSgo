<?php

namespace Tests\Feature;

use App\Models\DriverProfile;
use App\Models\ScheduledPayout;
use App\Models\User;
use App\Models\Wallet;
use App\Models\WalletLinkedAccount;
use App\Services\PaymentGatewayManager;
use App\Services\ScheduledPayoutService;
use Carbon\CarbonImmutable;
use Mockery;
use Tests\TestCase;

class ScheduledPayoutTest extends TestCase
{
    public function test_rider_can_read_disabled_default_without_enabling_payouts(): void
    {
        $rider = User::factory()->driver()->create();
        \App\Models\DriverProfile::factory()->create(['user_id' => $rider->id]);
        $this->activatePartner($rider);
        $this->actingAs($rider, 'sanctum')->getJson('/api/v1/wallets/my/scheduled-payout')
            ->assertOk()->assertJsonPath('data.enabled', false)
            ->assertJsonPath('data.timezone', 'Asia/Manila');
    }

    public function test_customer_cannot_configure_rider_payouts(): void
    {
        $this->actingAsRole('customer');
        $this->getJson('/api/v1/wallets/my/scheduled-payout')->assertForbidden();
    }

    private function rider(): User
    {
        $user = User::factory()->driver()->create();
        DriverProfile::factory()->create(['user_id' => $user->id]);
        $this->activatePartner($user);
        Wallet::factory()->create(['user_id' => $user->id, 'balance' => 800]);
        WalletLinkedAccount::create([
            'user_id' => $user->id, 'provider' => 'gcash',
            'account_details_encrypted' => ['account_number' => '09171234567', 'account_holder_name' => 'Test Rider'],
        ]);

        return $user;
    }

    private function settings(array $overrides = []): array
    {
        return array_merge(['enabled' => true, 'frequency' => 'daily', 'weekly_day' => 1,
            'monthly_day' => 1, 'time' => '09:00', 'threshold' => 500, 'account_provider' => 'gcash'], $overrides);
    }

    private function due(User $user, array $overrides = []): ScheduledPayout
    {
        return ScheduledPayout::create(array_merge($this->settings(), [
            'user_id' => $user->id, 'next_run_at' => now()->subMinute(),
        ], $overrides));
    }

    private function gateway(bool $uncertain = false): void
    {
        $gateway = Mockery::mock(PaymentGatewayManager::class);
        $gateway->shouldReceive('resolvePayoutProvider')->once()->andReturn('xendit');
        $request = $gateway->shouldReceive('createPayout')->once();
        if ($uncertain) {
            $request->andThrow(new \RuntimeException('Gateway timeout'));
        } else {
            $request->andReturn(['id' => 'test-payout', 'status' => 'PENDING']);
            $gateway->shouldReceive('normalizePayoutStatus')->once()->andReturn('pending');
        }
        $this->app->instance(PaymentGatewayManager::class, $gateway);
    }

    public function test_authentication_is_required(): void
    {
        $this->getJson('/api/v1/wallets/my/scheduled-payout')->assertUnauthorized();
    }

    public function test_settings_are_scoped_to_the_authenticated_rider_and_can_be_disabled(): void
    {
        $rider = $this->rider();
        $other = $this->rider();
        $this->actingAs($rider, 'sanctum')->putJson('/api/v1/wallets/my/scheduled-payout', $this->settings(['user_id' => $other->id]))
            ->assertOk()->assertJsonPath('data.enabled', true);
        $this->assertDatabaseHas('scheduled_payouts', ['user_id' => $rider->id, 'enabled' => true]);
        $this->assertDatabaseMissing('scheduled_payouts', ['user_id' => $other->id]);
        $this->putJson('/api/v1/wallets/my/scheduled-payout', $this->settings(['enabled' => false, 'account_provider' => null]))
            ->assertOk()->assertJsonPath('data.enabled', false)->assertJsonPath('data.next_run_at', null);
        $this->actingAs($other, 'sanctum')->getJson('/api/v1/wallets/my/scheduled-payout')
            ->assertOk()->assertJsonPath('data.enabled', false);
    }

    public function test_validation_rejects_invalid_schedule_and_unlinked_accounts(): void
    {
        $this->actingAs($this->rider(), 'sanctum');
        foreach ([['frequency' => 'yearly'], ['weekly_day' => 0], ['monthly_day' => 31], ['time' => '25:00'],
            ['threshold' => 0], ['threshold' => 100001], ['threshold' => 10.123], ['enabled' => null],
            ['account_provider' => 'maya'], ['account_provider' => null]] as $invalid) {
            $this->putJson('/api/v1/wallets/my/scheduled-payout', $this->settings($invalid))->assertUnprocessable();
        }
        $this->assertDatabaseCount('scheduled_payouts', 0);
    }

    public function test_restricted_rider_can_disable_but_cannot_enable_payouts(): void
    {
        $user = $this->rider();
        $this->due($user);
        $user->driverProfile->update(['status' => 'suspended']);
        $this->actingAs($user, 'sanctum')->getJson('/api/v1/wallets/my/scheduled-payout')->assertOk();
        $this->putJson('/api/v1/wallets/my/scheduled-payout', $this->settings())->assertForbidden();
        $this->putJson('/api/v1/wallets/my/scheduled-payout', $this->settings(['enabled' => false]))
            ->assertOk()->assertJsonPath('data.enabled', false)->assertJsonPath('data.next_run_at', null);
    }

    public function test_next_occurrence_uses_philippine_time_for_daily_weekly_and_monthly(): void
    {
        $after = CarbonImmutable::parse('2026-11-17 01:00:00', 'UTC'); // Tuesday 09:00 Manila
        foreach ([['daily', 1, 1, '2026-11-18 01:00:00'],
            ['weekly', 2, 1, '2026-11-24 01:00:00'],
            ['monthly', 1, 17, '2026-12-17 01:00:00']] as [$frequency, $week, $month, $expected]) {
            $schedule = new ScheduledPayout($this->settings(['frequency' => $frequency, 'weekly_day' => $week, 'monthly_day' => $month]));
            $this->assertSame($expected, $schedule->nextOccurrence($after)->format('Y-m-d H:i:s'));
        }
    }

    public function test_due_schedule_submits_once_and_debits_the_wallet_once(): void
    {
        $rider = $this->rider();
        $schedule = $this->due($rider);
        $this->gateway();
        $this->artisan('wallets:process-scheduled-payouts')->assertSuccessful();
        $this->artisan('wallets:process-scheduled-payouts')->assertSuccessful();
        $this->assertDatabaseCount('wallet_withdrawals', 1);
        $this->assertDatabaseHas('wallets', ['user_id' => $rider->id, 'balance' => 0]);
        $this->assertSame('submitted', $schedule->fresh()->last_result);
        $this->assertNotNull($schedule->fresh()->last_withdrawal_id);
        $this->assertTrue($schedule->fresh()->next_run_at->isFuture());
    }

    public function test_disabled_future_and_in_progress_occurrences_never_call_the_gateway(): void
    {
        $this->app->instance(PaymentGatewayManager::class, Mockery::mock(PaymentGatewayManager::class));
        foreach ([['enabled' => false], ['next_run_at' => now()->addDay()], ['last_result' => 'processing']] as $data) {
            $schedule = $this->due($this->rider(), $data);
            app(ScheduledPayoutService::class)->process($schedule->id);
        }
        $this->assertDatabaseCount('wallet_withdrawals', 0);
    }

    public function test_low_balance_and_restricted_riders_do_not_withdraw(): void
    {
        $this->app->instance(PaymentGatewayManager::class, Mockery::mock(PaymentGatewayManager::class));
        $rider = $this->rider();
        $schedule = $this->due($rider, ['threshold' => 900]);
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertSame('below_threshold', $schedule->fresh()->last_result);
        $rider = $this->rider();
        $rider->update(['is_active' => false]);
        $schedule = $this->due($rider);
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertSame('account_restricted', $schedule->fresh()->last_result);
        $this->assertDatabaseCount('wallet_withdrawals', 0);
    }

    public function test_uncertain_payout_reserves_funds_and_cannot_be_replayed(): void
    {
        $rider = $this->rider();
        $schedule = $this->due($rider);
        $this->gateway(uncertain: true);
        app(ScheduledPayoutService::class)->process($schedule->id);
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertSame('review_required', $schedule->fresh()->last_result);
        $this->assertDatabaseHas('wallet_withdrawals', ['user_id' => $rider->id, 'status' => 'verification_required']);
        $this->assertDatabaseCount('wallet_withdrawals', 1);
        $this->assertDatabaseHas('wallets', ['user_id' => $rider->id, 'balance' => 0]);
        $schedule->refresh()->update(['next_run_at' => now()->subMinute()]);
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertSame('withdrawal_pending', $schedule->fresh()->last_result);
    }

    public function test_active_delivery_prevents_automatic_withdrawal(): void
    {
        $user = $this->rider();
        \App\Models\Order::factory()->create(['driver_id' => $user->driverProfile->id, 'status' => 'accepted']);
        $schedule = $this->due($user);
        $this->app->instance(PaymentGatewayManager::class, Mockery::mock(PaymentGatewayManager::class));
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertSame('delivery_in_progress', $schedule->fresh()->last_result);
        $this->assertDatabaseCount('wallet_withdrawals', 0);
    }

    public function test_anomaly_review_and_revoked_registration_block_payouts(): void
    {
        $user = $this->rider();
        $schedule = $this->due($user);
        $anomaly = Mockery::mock(\App\Services\AnomalyDetectionService::class);
        $anomaly->shouldReceive('checkWalletAnomaly')->once()->andReturn(['anomalies' => [['severity' => 'critical']]]);
        $this->app->instance(\App\Services\AnomalyDetectionService::class, $anomaly);
        $this->app->instance(PaymentGatewayManager::class, Mockery::mock(PaymentGatewayManager::class));
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertSame('security_review', $schedule->fresh()->last_result);

        $user = $this->rider();
        $user->driverProfile->update(['status' => 'suspended']);
        $schedule = $this->due($user);
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertSame('account_restricted', $schedule->fresh()->last_result);
        $this->assertDatabaseCount('wallet_withdrawals', 0);
    }

    public function test_payout_is_capped_without_overdrawing_a_large_wallet(): void
    {
        $user = $this->rider();
        Wallet::where('user_id', $user->id)->update(['balance' => 100500]);
        $schedule = $this->due($user);
        $this->gateway();
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertDatabaseHas('wallet_withdrawals', ['user_id' => $user->id, 'amount' => 100000]);
        $this->assertDatabaseHas('wallets', ['user_id' => $user->id, 'balance' => 500]);
    }

    public function test_rejected_payout_reverses_the_debit_exactly_once(): void
    {
        $user = $this->rider();
        $schedule = $this->due($user);
        $gateway = Mockery::mock(PaymentGatewayManager::class);
        $gateway->shouldReceive('resolvePayoutProvider')->once()->andReturn('xendit');
        $gateway->shouldReceive('createPayout')->once()->andReturn(['id' => 'rejected', 'status' => 'FAILED']);
        $gateway->shouldReceive('normalizePayoutStatus')->once()->andReturn('failed');
        $this->app->instance(PaymentGatewayManager::class, $gateway);
        app(ScheduledPayoutService::class)->process($schedule->id);
        app(ScheduledPayoutService::class)->process($schedule->id);
        $this->assertDatabaseHas('wallets', ['user_id' => $user->id, 'balance' => 800]);
        $this->assertDatabaseHas('wallet_withdrawals', ['user_id' => $user->id, 'status' => 'reversed']);
        $this->assertDatabaseCount('wallet_transactions', 2);
    }
}
