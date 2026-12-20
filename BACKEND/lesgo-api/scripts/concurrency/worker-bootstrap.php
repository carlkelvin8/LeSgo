<?php

/**
 * Shared bootstrap for the concurrency test workers (separate OS processes).
 *
 * A worker boots the application from scratch, so any setting the parent test did not pass in the
 * environment would be read from the developer `.env` (real database, Redis, Firebase, payment
 * keys). This bootstrap therefore:
 *   1. refuses to run unless the database is a local/CI test database (same guard as the suite);
 *   2. forces every external side effect off (queue/cache/mail/broadcast/push/SMS/payments).
 */

use Illuminate\Contracts\Console\Kernel as ConsoleKernel;

require __DIR__.'/../../vendor/autoload.php';

foreach ([
    'APP_ENV' => 'testing',
    'QUEUE_CONNECTION' => 'sync',     // jobs run inline in the worker, nothing is left queued
    'CACHE_STORE' => 'array',
    'SESSION_DRIVER' => 'array',
    'MAIL_MAILER' => 'array',
    'BROADCAST_CONNECTION' => 'null',
    'FIREBASE_CREDENTIALS' => '',
    'TWILIO_SID' => '',
    'XENDIT_SECRET_KEY' => '',
    'PAYMONGO_SECRET_KEY' => '',
    'GEMINI_API_KEY' => '',
] as $key => $value) {
    putenv("{$key}={$value}");
    $_ENV[$key] = $_SERVER[$key] = $value;
}

$app = require __DIR__.'/../../bootstrap/app.php';
$app->make(ConsoleKernel::class)->bootstrap();

\Tests\TestDatabaseGuard::assertSafe($app);

// Belt and braces: block any outbound HTTP the code path might attempt.
\Illuminate\Support\Facades\Http::preventStrayRequests();
\Illuminate\Support\Facades\Http::fake();

return $app;
