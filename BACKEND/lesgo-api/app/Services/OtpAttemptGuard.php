<?php

namespace App\Services;

use App\Support\PhoneNumber;
use Illuminate\Support\Facades\Cache;

/**
 * Brute-force protection for phone OTP verification.
 *
 * Per-minute throttling alone still allows thousands of guesses a day against a
 * 6-digit code, but a blunt "lock the number" rule would let anyone lock a victim
 * out by failing on purpose. The guard therefore works in three layers:
 *
 *  1. Pair lock   - MAX_PAIR_FAILURES wrong codes from one IP for one number lock
 *                   that (number, IP) pair. The real owner, on a different IP, is
 *                   unaffected.
 *  2. Code revoke - every INVALIDATE_EVERY wrong codes for a number (from anyone)
 *                   the active provider verification is cancelled, so a guesser only
 *                   ever gets a handful of tries per code and the owner can simply
 *                   request a fresh one.
 *  3. Hourly cap  - a high per-number ceiling (MAX_NUMBER_FAILURES/hour) stops a
 *                   distributed guesser; it is far above any honest typing.
 */
class OtpAttemptGuard
{
    public const MAX_PAIR_FAILURES = 5;

    public const INVALIDATE_EVERY = 5;

    public const MAX_NUMBER_FAILURES = 30;

    public const PAIR_WINDOW_SECONDS = 600;

    public const NUMBER_WINDOW_SECONDS = 3600;

    public const LOCKOUT_SECONDS = 900;

    public static function isLocked(string $phone, ?string $ip): bool
    {
        if (Cache::has(self::pairLockKey($phone, $ip))) {
            return true;
        }

        // The hourly number-wide lock stops distributed guessing, but must not lock out the person who
        // requested the current code (the owner, on the device that asked for it). Review M1.
        return Cache::has(self::numberLockKey($phone)) && ! self::isCurrentRequester($phone, $ip);
    }

    /** Remember which IP asked for the number's current code (set on a successful send). */
    public static function recordRequester(string $phone, ?string $ip): void
    {
        Cache::put(self::requesterKey($phone), hash('sha256', (string) $ip), self::LOCKOUT_SECONDS);
    }

    public static function isCurrentRequester(string $phone, ?string $ip): bool
    {
        $stored = Cache::get(self::requesterKey($phone));

        return is_string($stored) && hash_equals($stored, hash('sha256', (string) $ip));
    }

    private static function requesterKey(string $phone): string
    {
        return 'otp_requester:'.PhoneNumber::canonical($phone);
    }

    public static function retryAfter(): int
    {
        return self::LOCKOUT_SECONDS;
    }

    /**
     * Record a wrong code.
     *
     * @return array{locked: bool, invalidate_code: bool}
     */
    public static function recordFailure(string $phone, ?string $ip): array
    {
        $pairFailures = self::bump(self::pairFailKey($phone, $ip), self::PAIR_WINDOW_SECONDS);
        $numberFailures = self::bump(self::numberFailKey($phone), self::NUMBER_WINDOW_SECONDS);

        $locked = false;

        if ($pairFailures >= self::MAX_PAIR_FAILURES) {
            Cache::put(self::pairLockKey($phone, $ip), true, self::LOCKOUT_SECONDS);
            Cache::forget(self::pairFailKey($phone, $ip));
            $locked = true;
        }

        if ($numberFailures >= self::MAX_NUMBER_FAILURES) {
            Cache::put(self::numberLockKey($phone), true, self::LOCKOUT_SECONDS);
            Cache::forget(self::numberFailKey($phone));
            $locked = true;
        }

        return [
            'locked' => $locked,
            'invalidate_code' => $numberFailures % self::INVALIDATE_EVERY === 0,
        ];
    }

    /**
     * A correct code proves possession of the number, so every counter and lock for
     * it is cleared. (Counters are per number, so verifying some other number can't
     * reset this one.)
     */
    public static function clear(string $phone, ?string $ip): void
    {
        Cache::forget(self::pairFailKey($phone, $ip));
        Cache::forget(self::pairLockKey($phone, $ip));
        Cache::forget(self::numberFailKey($phone));
        Cache::forget(self::numberLockKey($phone));
    }

    private static function bump(string $key, int $window): int
    {
        Cache::add($key, 0, $window);

        return (int) Cache::increment($key);
    }

    private static function pairFailKey(string $phone, ?string $ip): string
    {
        return 'otp_fail_pair:'.self::pairId($phone, $ip);
    }

    private static function pairLockKey(string $phone, ?string $ip): string
    {
        return 'otp_lock_pair:'.self::pairId($phone, $ip);
    }

    private static function numberFailKey(string $phone): string
    {
        return 'otp_fail_num:'.PhoneNumber::canonical($phone);
    }

    private static function numberLockKey(string $phone): string
    {
        return 'otp_lock_num:'.PhoneNumber::canonical($phone);
    }

    private static function pairId(string $phone, ?string $ip): string
    {
        return PhoneNumber::canonical($phone).':'.hash('sha256', (string) $ip);
    }
}
