<?php

namespace App\Support;

use Closure;
use Illuminate\Database\ConnectionInterface;
use Illuminate\Support\Facades\Log;
use Throwable;

final class Realtime
{
    /**
     * Run a broadcast after the surrounding transaction commits (immediately
     * when there is none). A WebSocket outage is logged, never thrown: the
     * change is already saved and the apps resynchronise from the API.
     */
    public static function afterCommit(ConnectionInterface $connection, Closure $broadcast): void
    {
        $connection->afterCommit(function () use ($broadcast) {
            try {
                $broadcast();
            } catch (Throwable $e) {
                Log::error('Realtime broadcast failed', ['error' => $e->getMessage()]);
                report($e);
            }
        });
    }
}
