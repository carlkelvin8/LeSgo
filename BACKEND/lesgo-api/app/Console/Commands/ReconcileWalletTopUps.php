<?php

namespace App\Console\Commands;

use App\Services\WalletTopUpReconciler;
use Illuminate\Console\Command;

class ReconcileWalletTopUps extends Command
{
    protected $signature = 'wallets:reconcile-topups {--days=3 : How far back to look for pending top-ups} {--limit=200}';

    protected $description = 'Credit LesPay top-ups that were paid at the gateway but are still pending';

    public function handle(WalletTopUpReconciler $reconciler): int
    {
        $days = max(1, (int) $this->option('days'));
        $counts = $reconciler->reconcilePending(now()->subDays($days), max(1, (int) $this->option('limit')));

        $this->table(['Result', 'Top-ups'], collect($counts)->map(fn ($n, $k) => [$k, $n])->values()->all());

        return self::SUCCESS;
    }
}
