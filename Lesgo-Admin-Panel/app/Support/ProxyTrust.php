<?php

namespace App\Support;

use Illuminate\Http\Middleware\TrustProxies;
use Illuminate\Http\Request;
use Illuminate\Support\Facades\URL;

/**
 * Reverse-proxy trust and canonical URLs.
 *
 * - TRUSTED_PROXIES is read from config (not env() in bootstrap/app.php), so it also works on hosts
 *   that load `.env` and run `config:cache`, where env() returns nothing at runtime.
 * - Only X-Forwarded-For/-Proto/-Port are honoured. X-Forwarded-Host is deliberately NOT trusted: a
 *   client-supplied host would otherwise flow into generated URLs (e.g. password-reset links).
 * - In production every generated URL is pinned to APP_URL over https, so even a forwarded or spoofed
 *   Host header cannot redirect a link.
 */
final class ProxyTrust
{
    public const HEADERS = Request::HEADER_X_FORWARDED_FOR
        | Request::HEADER_X_FORWARDED_PROTO
        | Request::HEADER_X_FORWARDED_PORT;

    public static function configure(): void
    {
        $trusted = trim((string) config('app.trusted_proxies', ''));

        if ($trusted !== '') {
            TrustProxies::at($trusted === '*' ? '*' : array_values(array_filter(array_map('trim', explode(',', $trusted)))));
            TrustProxies::withHeaders(self::HEADERS);
        }

        if (app()->isProduction() && str_starts_with((string) config('app.url'), 'https://')) {
            URL::forceRootUrl((string) config('app.url'));
            URL::forceScheme('https');
        }
    }
}
