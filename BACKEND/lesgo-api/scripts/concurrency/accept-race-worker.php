<?php

/**
 * Child process for tests/Feature/OrderAcceptanceRaceTest.php.
 *
 * Waits until a shared start timestamp so all workers hit the database at the same instant, then
 * performs one rider's "accept order" request through the normal HTTP kernel (middleware,
 * validation, locks and all).
 *
 * Usage: php accept-race-worker.php <orderId> <riderUserId> <startAtMicrotime>
 * Prints a single line: the HTTP status code.
 */

use App\Models\User;
use Illuminate\Contracts\Http\Kernel as HttpKernel;
use Illuminate\Http\Request;
use Laravel\Sanctum\Sanctum;

$app = require __DIR__.'/worker-bootstrap.php';

[, $orderId, $riderId, $startAt] = $argv + [null, null, null, null];

$rider = User::findOrFail((int) $riderId);
Sanctum::actingAs($rider, ['*']);

while (microtime(true) < (float) $startAt) {
    usleep(200);
}

$request = Request::create(
    "/api/v1/orders/{$orderId}/status",
    'PATCH',
    [],
    [],
    [],
    ['CONTENT_TYPE' => 'application/json', 'HTTP_ACCEPT' => 'application/json'],
    json_encode(['status' => 'accepted'])
);

$response = $app->make(HttpKernel::class)->handle($request);

echo $response->getStatusCode().PHP_EOL;
