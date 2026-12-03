<?php

namespace App\Http\Controllers\Api\Auth;

use App\Http\Controllers\Controller;
use App\Services\OtpAttemptGuard;
use App\Services\RegistrationDocumentService;
use App\Services\TwilioVerifyService;
use App\Support\PhoneNumber;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Log;

class OtpController extends Controller
{
    private TwilioVerifyService $twilioVerifyService;

    public function __construct(TwilioVerifyService $twilioVerifyService)
    {
        $this->twilioVerifyService = $twilioVerifyService;
    }

    /**
     * POST /api/v1/auth/otp/send
     * Send OTP verification code using Twilio Verify API
     */
    public function send(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'phone_number' => 'required|string|min:7|max:20',
            'channel' => 'sometimes|string|in:sms,call', // Optional: sms or call
        ]);

        $phone = $validated['phone_number'];
        $channel = $validated['channel'] ?? 'sms';

        Log::info('OTP send request', [
            'phone' => $this->maskPhone($phone),
            'channel' => $channel,
        ]);

        // Use Twilio Verify service
        $result = $this->twilioVerifyService->sendVerification($phone, $channel);

        if ($result['success']) {
            OtpAttemptGuard::recordRequester($phone, $request->ip());

            return response()->json([
                'success' => true,
                'message' => $result['message'],
                'status' => $result['status'],
                'channel' => $channel,
            ]);
        }

        Log::warning('Twilio OTP send failed', [
            'phone' => $this->maskPhone($phone),
            'error' => $result['error'] ?? $result['message'] ?? 'unknown',
        ]);

        if ($this->fallbackAllowed()) {
            return $this->sendFallbackOtp($phone);
        }

        return response()->json([
            'success' => false,
            'message' => 'Unable to send a verification code right now. Please try again later.',
        ], 503);
    }

    /**
     * POST /api/v1/auth/otp/verify
     * Verify OTP code using Twilio Verify API
     */
    public function verify(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'phone_number' => 'required|string|min:7|max:20',
            'otp' => 'required|string|min:4|max:8',
        ]);

        $phone = $validated['phone_number'];

        // Brute-force guard (see OtpAttemptGuard): locks the (number, IP) pair after repeated
        // wrong codes, revokes the active provider code every few misses, and caps hourly
        // failures per number. The number's real owner is not locked out by someone else's guesses.
        $ip = $request->ip();
        if (OtpAttemptGuard::isLocked($phone, $ip)) {
            return response()->json([
                'success' => false,
                'verified' => false,
                'message' => 'Too many incorrect codes. Please wait and request a new code.',
                'retry_after' => OtpAttemptGuard::retryAfter(),
            ], 429)->header('Retry-After', (string) OtpAttemptGuard::retryAfter());
        }

        $response = $this->performVerify($request, $validated);

        if ($response->getStatusCode() === 200) {
            OtpAttemptGuard::clear($phone, $ip);
        } elseif ($response->getStatusCode() === 422) {
            $outcome = OtpAttemptGuard::recordFailure($phone, $ip);

            if ($outcome['invalidate_code']) {
                // Burn the code being guessed; the owner just requests a new one.
                try {
                    $this->twilioVerifyService->cancelVerification($phone);
                } catch (\Throwable $e) {
                    Log::warning('Could not revoke OTP after repeated failures', ['exception' => get_class($e)]);
                }
            }

            if ($outcome['locked']) {
                Log::warning('OTP verification locked after repeated failures', [
                    'phone' => $this->maskPhone($phone),
                    'ip' => $ip,
                ]);
            }
        }

        return $response;
    }

    private function performVerify(Request $request, array $validated): JsonResponse
    {
        $phone = $validated['phone_number'];
        $code = $validated['otp'];

        Log::info('OTP verify request', [
            'phone' => $this->maskPhone($phone),
            'ip' => $request->ip(),
            'user_agent' => $request->userAgent(),
        ]);

        $fallbackKey = $this->fallbackCacheKey($phone);
        if ($this->fallbackAllowed() && Cache::has($fallbackKey)) {
            return $this->verifyFallbackOtp($phone, $code);
        }

        // Use Twilio Verify service
        $result = $this->twilioVerifyService->verifyCode($phone, $code);

        if ($result['success'] && $result['valid']) {
            // Mark phone as verified in session/cache for registration flow
            $verificationKey = RegistrationDocumentService::phoneVerificationCacheKey($phone);
            Cache::put($verificationKey, true, now()->addHours(1));

            Log::info('OTP verification successful', [
                'phone' => $this->maskPhone($phone),
                'verification_sid' => $result['sid'] ?? null,
            ]);

            return response()->json([
                'success' => true,
                'verified' => true,
                'phone_verification_token' => \App\Services\RegistrationPhoneProof::issue($phone),
                'message' => $result['message'],
                'status' => $result['status'],
            ]);
        }

        Log::warning('OTP verification failed', [
            'phone' => $this->maskPhone($phone),
            'status' => $result['status'] ?? 'unknown',
            'error' => $result['error'] ?? 'Invalid code',
        ]);

        return response()->json([
            'success' => false,
            'verified' => false,
            'message' => $result['message'],
            'error' => $result['error'] ?? 'Invalid verification code',
        ], 422);
    }

    /**
     * POST /api/v1/auth/otp/cancel
     * Cancel pending verification (optional endpoint)
     */
    public function cancel(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'phone_number' => 'required|string|min:7|max:20',
        ]);

        $phone = $validated['phone_number'];

        // Only the client that requested the current code may cancel it; otherwise anyone could kill a
        // victim's live code with one unauthenticated call (review M1). Same generic answer either way.
        if (! OtpAttemptGuard::isCurrentRequester($phone, $request->ip())) {
            return response()->json(['success' => true, 'message' => 'Verification cancelled.']);
        }

        if ($this->fallbackAllowed() && Cache::forget($this->fallbackCacheKey($phone))) {
            return response()->json([
                'success' => true,
                'message' => 'Verification cancelled.',
            ]);
        }

        $result = $this->twilioVerifyService->cancelVerification($phone);

        return response()->json($result, $result['success'] ? 200 : 422);
    }

    /**
     * Fallback OTP system for development/testing
     */
    private function sendFallbackOtp(string $phone): JsonResponse
    {
        try {
            // Generate 6-digit OTP
            $otp = str_pad((string) random_int(100000, 999999), 6, '0', STR_PAD_LEFT);

            // Store in cache for 10 minutes
            $cacheKey = $this->fallbackCacheKey($phone);
            Cache::put($cacheKey, $otp, now()->addMinutes(10));

            Log::info('Fallback OTP generated', [
                'phone' => $this->maskPhone($phone),
            ]);

            return response()->json([
                'success' => true,
                'message' => 'Verification code sent (fallback mode)',
                'status' => 'pending',
                'channel' => 'sms',
                'otp' => $otp,
                'fallback' => true,
            ]);

        } catch (\Exception $e) {
            Log::error('Fallback OTP generation failed', [
                'phone' => $this->maskPhone($phone),
                'error' => $e->getMessage(),
            ]);

            return response()->json([
                'success' => false,
                'message' => 'Failed to generate verification code',
                'error' => $e->getMessage(),
            ], 500);
        }
    }

    /**
     * Verify fallback OTP for development/testing
     */
    private function verifyFallbackOtp(string $phone, string $code): JsonResponse
    {
        $cacheKey = $this->fallbackCacheKey($phone);
        $storedOtp = Cache::get($cacheKey);

        if (! $storedOtp) {
            return response()->json([
                'success' => false,
                'verified' => false,
                'message' => 'Verification code has expired. Please request a new one.',
                'fallback' => true,
            ], 422);
        }

        if (! is_string($storedOtp) || ! hash_equals($storedOtp, $code)) {
            return response()->json([
                'success' => false,
                'verified' => false,
                'message' => 'Invalid verification code. Please try again.',
                'fallback' => true,
            ], 422);
        }

        // Valid OTP - remove from cache and mark as verified
        Cache::forget($cacheKey);
        $verificationKey = RegistrationDocumentService::phoneVerificationCacheKey($phone);
        Cache::put($verificationKey, true, now()->addHours(1));

        Log::info('Fallback OTP verification successful', [
            'phone' => $this->maskPhone($phone),
        ]);

        return response()->json([
            'success' => true,
            'verified' => true,
                'phone_verification_token' => \App\Services\RegistrationPhoneProof::issue($phone),
            'message' => 'Phone number verified successfully (fallback mode)',
            'status' => 'approved',
            'fallback' => true,
        ]);
    }

    /**
     * Check if phone number is verified (helper method for registration)
     */
    public function checkVerification(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'phone_number' => 'required|string|min:7|max:20',
        ]);

        $phone = $validated['phone_number'];
        // This endpoint is for an authenticated user's own account status.
        // Public registration already receives a signed phone proof from the
        // OTP verification response and must not use this phone-number oracle.
        if ((string) $request->user()->phone_number !== (string) $phone) {
            return response()->json([
                'message' => 'Phone verification status is unavailable.',
            ], 404);
        }

        $verificationKey = RegistrationDocumentService::phoneVerificationCacheKey($phone);
        $isVerified = Cache::has($verificationKey);

        return response()->json([
            'phone_number' => $phone,
            'verified' => $isVerified,
            'message' => $isVerified
                ? 'Phone number is verified'
                : 'Phone number is not verified',
        ]);
    }

    /**
     * Mask phone number for display: +639171234567 → +63917***4567
     */
    private function maskPhone(string $phone): string
    {
        if (strlen($phone) < 7) {
            return $phone;
        }

        return substr($phone, 0, -7).'***'.substr($phone, -4);
    }

    private function fallbackAllowed(): bool
    {
        return app()->environment('local', 'testing')
            && (bool) config('services.otp.allow_local_fallback', false);
    }

    private function fallbackCacheKey(string $phone): string
    {
        return 'fallback_otp:'.PhoneNumber::canonical($phone);
    }
}
