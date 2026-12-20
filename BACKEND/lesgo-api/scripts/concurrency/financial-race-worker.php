<?php

/**
 * Child process for tests/Feature/FinancialConcurrencyTest.php (PostgreSQL only; production engine).
 *
 * Usage:
 *   php financial-race-worker.php <startAt> debit   <userId> <amount>
 *   php financial-race-worker.php <startAt> settle  <orderId>
 *   php financial-race-worker.php <startAt> webhook <callbackToken> <base64-json-payload>
 *   php financial-race-worker.php <startAt> deadlock <firstWalletId> <secondWalletId> <attempts>
 *
 * Prints one line: "ok", "refused:<ExceptionClass>", or an HTTP status for "webhook".
 */

use App\Models\Order;
use App\Models\User;
use App\Services\OrderSettlementService;
use App\Models\Wallet;
use App\Services\WalletService;
use Illuminate\Support\Facades\DB;
use Illuminate\Contracts\Http\Kernel as HttpKernel;
use Illuminate\Http\Request;

$app = require __DIR__.'/worker-bootstrap.php';

$startAt = (float) ($argv[1] ?? 0);
$mode = $argv[2] ?? '';

// Prepare everything that does not touch the contended rows before the start line.
$prepared = match ($mode) {
    'debit' => [User::findOrFail((int) $argv[3]), (float) $argv[4]],
    'settle' => [(int) $argv[3]],
    'webhook' => [$argv[3], (string) base64_decode($argv[4])],
    'deadlock' => [(int) $argv[3], (int) $argv[4], (int) $argv[5]],
    default => throw new InvalidArgumentException("unknown mode {$mode}"),
};

if ($mode === 'webhook') {
    config(['services.xendit.webhook_token' => $prepared[0]]);
}

while (microtime(true) < $startAt) {
    usleep(200);
}

try {
    if ($mode === 'deadlock') {
        // Lock two wallet rows in the given order inside ONE top-level transaction, with a pause in
        // between, so two workers using opposite orders deadlock. Uses the same retry mechanism as
        // WalletService (DB::transaction attempts). Prints how many attempts it took.
        [$first, $second, $attempts] = $prepared;
        $tries = 0;
        DB::transaction(function () use ($first, $second, &$tries) {
            $tries++;
            Wallet::whereKey($first)->lockForUpdate()->firstOrFail();
            DB::select('select pg_sleep(0.5)');
            Wallet::whereKey($second)->lockForUpdate()->firstOrFail();
            Wallet::whereKey($first)->increment('balance', 1);
            Wallet::whereKey($second)->increment('balance', 1);
        }, $attempts);
        echo "ok:tries={$tries}".PHP_EOL;
    } elseif ($mode === 'debit') {
        WalletService::debit($prepared[0], $prepared[1], 'Concurrency test withdrawal');
        echo "ok\n";
    } elseif ($mode === 'settle') {
        OrderSettlementService::settleCompletedOrder(Order::findOrFail($prepared[0]));
        echo "ok\n";
    } else {
        $request = Request::create('/api/v1/webhooks/payments/xendit', 'POST', [], [], [], [
            'CONTENT_TYPE' => 'application/json',
            'HTTP_ACCEPT' => 'application/json',
            'HTTP_X_CALLBACK_TOKEN' => $prepared[0],
        ], $prepared[1]);
        echo $app->make(HttpKernel::class)->handle($request)->getStatusCode()."\n";
    }
} catch (\Throwable $e) {
    echo 'refused:'.get_class($e)."\n";
}
