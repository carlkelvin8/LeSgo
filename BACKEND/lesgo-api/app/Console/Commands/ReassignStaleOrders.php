<?php

namespace App\Console\Commands;

use App\Models\Order;
use App\Services\OrderDispatchService;
use App\Services\OrderDriverWalletService;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;

/**
 * Detects orders stuck in "accepted" whose rider has gone silent, and offers them
 * to other riders again.
 *
 * Time alone proves nothing: a rider on a long way to the pickup, or waiting for
 * food, is also "accepted" for longer than the timeout. Taking the order from
 * them made them look free, so the next booking was assigned in its place.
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
        {--timeout=10 : Minutes in accepted without a sign of the rider before the order is stale}
        {--dry-run : Show what would be reassigned without actually doing it}';

    protected $description = 'Reassign orders stuck in accepted status (driver went offline)';

    public function handle(OrderDispatchService $dispatch): int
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
            // Reopened by an admin after it was completed: its rider was already paid.
            ->whereNull('completed_at')
            ->with('driverProfile.user')
            ->get()
            ->reject(fn (Order $order) => $order->driverProfile?->wasInContactSince($cutoff));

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
                        ->whereNull('completed_at')
                        ->lockForUpdate()
                        ->first();

                    // The rider may also have come back into contact.
                    if (! $locked || $locked->driverProfile?->wasInContactSince($cutoff)) {
                        return false;
                    }

                    // Refund the driver's shipping fee hold
                    OrderDriverWalletService::refundDriverOnCancel($locked);

                    $locked->returnToPool();

                    return true;
                });

                if (! $reassigned) {
                    continue;
                }

                $dispatch->publish($order->fresh());

                Log::info('Stale order reassigned', [
                    'order_id'   => $order->id,
                    'old_driver' => $driverName,
                    'timeout_min' => $timeoutMinutes,
                ]);

                $this->line("  ✓ Order #{$order->id} offered to other riders again (was with {$driverName})");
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
