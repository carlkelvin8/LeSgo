<?php

namespace Tests\Feature;

use App\Services\OtpAttemptGuard;
use App\Services\TwilioVerifyService;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Mockery;
use Tests\TestCase;

class OtpBruteForceTest extends TestCase
{
    use RefreshDatabase;

    private function wrong(): array
    {
        return ['success' => false, 'valid' => false, 'message' => 'Invalid code', 'status' => 'pending'];
    }

    public function test_one_ip_is_locked_after_repeated_wrong_codes_even_when_formatting_changes(): void
    {
        $twilio = Mockery::mock(TwilioVerifyService::class);
        // Exactly MAX_PAIR_FAILURES provider checks: the locked attempt never reaches the provider.
        $twilio->shouldReceive('verifyCode')->times(OtpAttemptGuard::MAX_PAIR_FAILURES)->andReturn($this->wrong());
        // The 5th miss also revokes the code being guessed.
        $twilio->shouldReceive('cancelVerification')->once()->andReturn(['success' => true]);
        $this->app->instance(TwilioVerifyService::class, $twilio);

        foreach (['+639171234567', '09171234567', '0917 123 4567', '639171234567', '+63 917 123 4567'] as $i => $phone) {
            $this->postJson('/api/v1/auth/otp/verify', ['phone_number' => $phone, 'otp' => '00000'.$i])
                ->assertStatus(422);
        }

        $this->postJson('/api/v1/auth/otp/verify', ['phone_number' => '09171234567', 'otp' => '123456'])
            ->assertStatus(429)
            ->assertJsonPath('verified', false)
            ->assertHeader('Retry-After');
    }

    public function test_a_guesser_cannot_lock_the_real_owner_out_from_another_ip(): void
    {
        // An attacker burns their (number, IP) budget...
        for ($i = 0; $i < OtpAttemptGuard::MAX_PAIR_FAILURES; $i++) {
            OtpAttemptGuard::recordFailure('+639171234567', '203.0.113.50');
        }
        $this->assertTrue(OtpAttemptGuard::isLocked('09171234567', '203.0.113.50'));

        // ...but the owner, on their own connection, can still verify.
        $this->assertFalse(OtpAttemptGuard::isLocked('+639171234567', '198.51.100.7'));

        $twilio = Mockery::mock(TwilioVerifyService::class);
        $twilio->shouldReceive('verifyCode')->once()->andReturn(
            ['success' => true, 'valid' => true, 'message' => 'ok', 'status' => 'approved']
        );
        $this->app->instance(TwilioVerifyService::class, $twilio);

        $this->withServerVariables(['REMOTE_ADDR' => '198.51.100.7'])
            ->postJson('/api/v1/auth/otp/verify', ['phone_number' => '+639171234567', 'otp' => '123456'])
            ->assertOk()
            ->assertJsonPath('verified', true);
    }

    public function test_the_active_code_is_revoked_every_few_misses_from_any_source(): void
    {
        $flags = [];
        foreach (range(1, 10) as $i) {
            $flags[] = OtpAttemptGuard::recordFailure('+639171234567', '203.0.113.'.$i)['invalidate_code'];
        }

        $this->assertSame([false, false, false, false, true, false, false, false, false, true], $flags);
    }

    public function test_distributed_guessing_hits_the_hourly_number_ceiling(): void
    {
        for ($i = 1; $i <= OtpAttemptGuard::MAX_NUMBER_FAILURES; $i++) {
            OtpAttemptGuard::recordFailure('+639171234567', '10.1.'.intdiv($i, 250).'.'.($i % 250));
        }

        // Every IP, including a brand new one, is now refused for that number.
        $this->assertTrue(OtpAttemptGuard::isLocked('09171234567', '192.0.2.99'));
        $this->assertFalse(OtpAttemptGuard::isLocked('+639999999999', '192.0.2.99'));
    }

    public function test_a_stranger_spamming_wrong_codes_cannot_rate_limit_the_owner(): void
    {
        $twilio = Mockery::mock(TwilioVerifyService::class);
        $twilio->shouldReceive('verifyCode')->andReturn(
            $this->wrong(), $this->wrong(), $this->wrong(), $this->wrong(), $this->wrong(),
            ['success' => true, 'valid' => true, 'message' => 'ok', 'status' => 'approved'],
        );
        $twilio->shouldReceive('cancelVerification')->andReturn(['success' => true]);
        $this->app->instance(TwilioVerifyService::class, $twilio);

        // The attacker exhausts the per-minute verify budget (30 in testing) from their own IP...
        for ($i = 0; $i < 31; $i++) {
            $this->withServerVariables(['REMOTE_ADDR' => '203.0.113.50'])
                ->postJson('/api/v1/auth/otp/verify', ['phone_number' => '+639171234567', 'otp' => '000000']);
        }

        // ...but the owner, from their own IP, is still served (not 429).
        $this->withServerVariables(['REMOTE_ADDR' => '198.51.100.7'])
            ->postJson('/api/v1/auth/otp/verify', ['phone_number' => '+639171234567', 'otp' => '123456'])
            ->assertOk()->assertJsonPath('verified', true);
    }

    public function test_the_number_wide_lock_never_blocks_whoever_requested_the_current_code(): void
    {
        OtpAttemptGuard::recordRequester('+639171234567', '198.51.100.7'); // the owner asked for a code
        for ($i = 1; $i <= OtpAttemptGuard::MAX_NUMBER_FAILURES; $i++) {
            OtpAttemptGuard::recordFailure('+639171234567', '10.2.'.intdiv($i, 250).'.'.($i % 250));
        }

        $this->assertTrue(OtpAttemptGuard::isLocked('+639171234567', '192.0.2.99'), 'strangers are locked');
        $this->assertFalse(OtpAttemptGuard::isLocked('+639171234567', '198.51.100.7'), 'the requester is not');
    }

    public function test_only_the_requester_can_cancel_the_live_code(): void
    {
        $twilio = Mockery::mock(TwilioVerifyService::class);
        $twilio->shouldReceive('sendVerification')->once()->andReturn(['success' => true, 'message' => 'sent', 'status' => 'pending']);
        $twilio->shouldReceive('cancelVerification')->once()->andReturn(['success' => true]); // exactly once: the owner
        $this->app->instance(TwilioVerifyService::class, $twilio);

        $this->withServerVariables(['REMOTE_ADDR' => '198.51.100.7'])
            ->postJson('/api/v1/auth/otp/send', ['phone_number' => '+639171234567'])->assertOk();

        // A stranger's cancel looks successful but does nothing.
        $this->withServerVariables(['REMOTE_ADDR' => '203.0.113.50'])
            ->postJson('/api/v1/auth/otp/cancel', ['phone_number' => '+639171234567'])->assertOk();

        $this->withServerVariables(['REMOTE_ADDR' => '198.51.100.7'])
            ->postJson('/api/v1/auth/otp/cancel', ['phone_number' => '+639171234567'])->assertOk();
    }

    public function test_successful_verification_clears_previous_failures(): void
    {
        $twilio = Mockery::mock(TwilioVerifyService::class);
        $twilio->shouldReceive('verifyCode')->times(3)->andReturn(
            $this->wrong(),
            $this->wrong(),
            ['success' => true, 'valid' => true, 'message' => 'ok', 'status' => 'approved'],
        );
        $this->app->instance(TwilioVerifyService::class, $twilio);

        $payload = ['phone_number' => '+639171234567', 'otp' => '123456'];
        $this->postJson('/api/v1/auth/otp/verify', $payload)->assertStatus(422);
        $this->postJson('/api/v1/auth/otp/verify', $payload)->assertStatus(422);
        $this->postJson('/api/v1/auth/otp/verify', $payload)->assertOk()->assertJsonPath('verified', true);

        $this->assertFalse(OtpAttemptGuard::isLocked('+639171234567', '127.0.0.1'));
    }

    public function test_otp_rate_limit_budget_is_shared_across_phone_formats(): void
    {
        $twilio = Mockery::mock(TwilioVerifyService::class);
        $twilio->shouldReceive('sendVerification')
            ->andReturn(['success' => true, 'message' => 'sent', 'status' => 'pending']);
        $this->app->instance(TwilioVerifyService::class, $twilio);

        // Testing env allows 30/min per number: 31 sends spelled four ways hit ONE bucket.
        $formats = ['+639171234567', '09171234567', '0917 123 4567', '+63 917 123 4567'];
        $last = null;
        for ($i = 0; $i < 31; $i++) {
            $last = $this->postJson('/api/v1/auth/otp/send', ['phone_number' => $formats[$i % 4]]);
        }

        $last->assertStatus(429);
    }

    public function test_the_number_sent_to_twilio_is_the_one_used_for_state_keys(): void
    {
        $normalize = new \ReflectionMethod(TwilioVerifyService::class, 'normalizePhoneNumber');
        $normalize->setAccessible(true);
        $twilio = (new \ReflectionClass(TwilioVerifyService::class))->newInstanceWithoutConstructor();

        foreach (['09171234567', '+63 917 123 4567', '639171234567', '0063 917 123 4567'] as $input) {
            $this->assertSame(
                '+'.\App\Support\PhoneNumber::canonical($input),
                $normalize->invoke($twilio, $input),
                "Twilio target and canonical key diverge for {$input}"
            );
        }
    }
}
