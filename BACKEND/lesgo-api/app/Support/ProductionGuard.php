<?php

namespace App\Support;

/**
 * Detects unsafe production configuration.
 *
 * Returns human-readable problems only. It never includes configuration
 * *values*, so the output is safe to log or print in CI.
 */
final class ProductionGuard
{
    /**
     * @return list<string> problems; empty when the configuration is safe
     */
    public static function problems(): array
    {
        $problems = [];

        if (config('app.debug')) {
            $problems[] = 'APP_DEBUG must be false in production (stack traces and config would be exposed).';
        }

        if ((string) config('app.key') === '') {
            $problems[] = 'APP_KEY is not set.';
        }

        if (! str_starts_with((string) config('app.url'), 'https://')) {
            $problems[] = 'APP_URL must use https://.';
        }

        $origins = (array) config('cors.allowed_origins', []);
        if (in_array('*', $origins, true)) {
            $problems[] = 'CORS_ALLOWED_ORIGINS must not contain "*" in production.';
        }

        if (config('services.otp.allow_local_fallback')) {
            $problems[] = 'OTP_ALLOW_LOCAL_FALLBACK must be false (it returns OTP codes in API responses).';
        }

        if (config('database.default') === 'sqlite') {
            $problems[] = 'DB_CONNECTION must not be sqlite in production.';
        }

        return [...$problems, ...self::seedTimeProblems()];
    }

    /**
     * Problems that make serving HTTP unsafe. The app refuses to boot a web request while any exist.
     *
     * @return list<string>
     */
    public static function requestBlockingProblems(): array
    {
        return array_values(array_diff(self::problems(), self::seedTimeProblems()));
    }

    /**
     * Only dangerous when a seeder runs, and TestMerchantSeeder itself refuses in production. Reported
     * by the deploy preflight, but not allowed to take every request down (the deployed branch's
     * cloud.yml sets SEED_TEST_ACCOUNTS=true).
     *
     * @return list<string>
     */
    private static function seedTimeProblems(): array
    {
        return config('app.seed_test_accounts')
            ? ['SEED_TEST_ACCOUNTS must be false in production (it asks the seeder for known-password test accounts).']
            : [];
    }
}
