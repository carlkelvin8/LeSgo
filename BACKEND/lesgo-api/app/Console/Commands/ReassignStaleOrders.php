<?php

namespace App\Console\Commands;

use App\Models\Order;
use App\Services\OrderDriverWalletService;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;

/**
 * Detects orders stuck in "accepted" status where the driver hasn't progressed
 * within a configurable timeout. Resets them to "pending" so another driver can pick up.
 *
 * Recommended schedule: every 5 minutes via Laravel scheduler.
 *
 * Usage:
 *   php artisan orders:reassign-stale
 *   php artisan orders:reassign-stale --timeout=15  (minutes)
 *   php artisan orders:reassign-stale --dry-run
 */
class ReassignStaleOrders extends Command
{
    protected $signature = 'orders:reassign-stale
        {--timeout=10 : Minutes before an accepted order is considered stale}
        {--dry-run : Show what would be reassigned without actually doing it}';

    protected $description = 'Reassign orders stuck in accepted status (driver went offline)';

    public function handle(): int
    {
        $timeoutMinutes = (int) $this->option('timeout');
        $dryRun = (bool) $this->option('dry-run');
        $cutoff = now()->subMinutes($timeoutMinutes);

        // Only orders that went stale recently. Orders stuck in "accepted" for longer than the catch-up
        // window (e.g. while the scheduler was not running) are reported, not reassigned/refunded
        // automatically. See config/scheduler.php.
        $staleOrders = Order::where('status', 'accepted')
            ->where('accepted_at', '<', $cutoff)
            ->where('accepted_at', '>=', \App\Support\SchedulerWindow::backlogCutoff())
            ->whereNotNull('driver_id')
            ->get();

        if ($staleOrders->isEmpty()) {
            $this->info('No stale orders found.');
            return self::SUCCESS;
        }

        $this->info("Found {$staleOrders->count()} stale order(s) (accepted > {$timeoutMinutes} min ago).");

        foreach ($staleOrders as $order) {
            $driverName = $order->driverProfile?->user?->name ?? 'Unknown';

            if ($dryRun) {
                $this->line("  [DRY RUN] Order #{$order->id} — accepted by {$driverName} at {$order->accepted_at}");
                continue;
            }

            try {
                $reassigned = DB::transaction(function () use ($order, $cutoff) {
                    // The list above was read without a lock: the rider may have
                    // moved on since, so check again before taking the order away.
                    $locked = Order::whereKey($order->id)
                        ->where('status', 'accepted')
                        ->where('driver_id', $order->driver_id)
                        ->where('accepted_at', '<', $cutoff)
                        ->lockForUpdate()
                        ->first();

                    if (! $locked) {
                        return false;
                    }

                    // Refund the driver's shipping fee hold
                    OrderDriverWalletService::refundDriverOnCancel($locked);

                    // Reset order to pending so it appears in available orders again
                    $locked->update([
                        'status'      => 'pending',
                        'driver_id'   => null,
                        'accepted_at' => null,
                    ]);

                    return true;
                });

                if (! $reassigned) {
                    continue;
                }

                Log::info('Stale order reassigned', [
                    'order_id'   => $order->id,
                    'old_driver' => $driverName,
                    'timeout_min' => $timeoutMinutes,
                ]);

                $this->line("  ✓ Order #{$order->id} reset to pending (was with {$driverName})");
            } catch (\Throwable $e) {
                Log::error('Failed to reassign stale order', [
                    'order_id' => $order->id,
                    'error'    => $e->getMessage(),
                ]);
                $this->error("  ✗ Order #{$order->id} failed: {$e->getMessage()}");
            }
        }

        return self::SUCCESS;
    }
}
