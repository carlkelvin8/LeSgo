<?php

/**
 * Child process for tests/Feature/OrderAcceptanceRaceTest.php.
 *
 * Waits until a shared start timestamp, then runs the automatic rider assignment
 * for one order, as a queue worker would.
 *
 * Usage: php auto-assign-worker.php <orderId> <startAtMicrotime>
 * Prints a single line: 200 when a rider was assigned, 409 when none was free.
 */

use App\Models\Order;
use App\Services\DriverAssignmentService;

$app = require __DIR__.'/worker-bootstrap.php';

[, $orderId, $startAt] = $argv + [null, null, null];

$order = Order::findOrFail((int) $orderId);

while (microtime(true) < (float) $startAt) {
    usleep(200);
}

echo ($app->make(DriverAssignmentService::class)->autoAssignDriver($order) ? 200 : 409).PHP_EOL;
