<?php

namespace App\Support;

/**
 * Detects unsafe production configuration for the admin panel.
 *
 * The admin panel controls payouts, users and verification, so its session must be protected
 * more strictly than a public site. Returns human-readable problems only, never configuration
 * values, so the output is safe to log or print in CI.
 *
 * @return list<string>
 */
final class ProductionGuard
{
    /**
     * @return list<string>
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

        // Session cookies carry admin authority: they must never travel over plain HTTP.
        if (config('session.secure') !== true) {
            $problems[] = 'SESSION_SECURE_COOKIE must be true so the admin session cookie is HTTPS-only.';
        }

        if (config('session.http_only') !== true) {
            $problems[] = 'SESSION_HTTP_ONLY must be true.';
        }

        return $problems;
    }
}
