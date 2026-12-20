<?php

namespace App\Console\Commands;

use App\Models\Order;
use App\Models\RegistrationFeePayment;
use App\Services\OrderSettlementService;
use App\Support\SchedulerWindow;
use Illuminate\Console\Command;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * READ-ONLY report of what each scheduled job would do if the scheduler started now.
 *
 * Run it (against the target environment, with authorization) BEFORE enabling `schedule:run`, and
 * decide what to do with the "backlog" rows, which the jobs will NOT touch automatically.
 * It never writes: only SELECT/COUNT queries.
 */
class SchedulerBacklogReport extends Command
{
    protected $signature = 'lesgo:scheduler-backlog';

    protected $description = 'Read-only: show what each scheduled job would process now, and the backlog it will hold back';

    public function handle(): int
    {
        $cutoff = SchedulerWindow::backlogCutoff();
        $this->info('Catch-up window: records newer than '.$cutoff->toDateTimeString().' (UTC) are processed automatically.');

        $rows = [];

        // orders:process-scheduled
        $scheduled = fn () => Order::where('status', 'scheduled')->where(function ($q) {
            $q->where(fn ($x) => $x->whereNotNull('scheduled_delivery_time')->where('scheduled_delivery_time', '<=', now()))
                ->orWhere(fn ($x) => $x->whereNull('scheduled_delivery_time')->whereNotNull('scheduled_at')->where('scheduled_at', '<=', now()));
        });
        $scheduledOld = $scheduled()->where(fn ($q) => $q->where('scheduled_delivery_time', '<', $cutoff)
            ->orWhere(fn ($x) => $x->whereNull('scheduled_delivery_time')->where('scheduled_at', '<', $cutoff)))->count();
        $rows[] = ['orders:process-scheduled', 'past-due scheduled orders → dispatched to riders', $scheduled()->count() - $scheduledOld, $scheduledOld];

        // orders:reassign-stale (default --timeout=10)
        $stale = fn () => Order::where('status', 'accepted')->whereNotNull('driver_id')->where('accepted_at', '<', now()->subMinutes(10));
        $staleOld = $stale()->where('accepted_at', '<', $cutoff)->count();
        $rows[] = ['orders:reassign-stale', 'orders stuck in "accepted" → reassigned, rider hold refunded', $stale()->count() - $staleOld, $staleOld];

        // AutoCancelStaleOrdersJob
        $unassigned = fn () => Order::query()->dispatchableToDrivers()->where('created_at', '<', now()->subMinutes(30));
        $unassignedOld = $unassigned()->where('created_at', '<', $cutoff)->count();
        $paidOld = $unassigned()->where('created_at', '<', $cutoff)
            ->whereIn(DB::raw('lower(payment_method)'), OrderSettlementService::ONLINE_METHODS)
            ->where('payment_status', 'paid')->count();
        $rows[] = ['AutoCancelStaleOrdersJob', 'unassigned >30 min → cancelled (+ automatic gateway refund if paid online)', $unassigned()->count() - $unassignedOld, $unassignedOld." ({$paidOld} paid online)"];

        // registration-fees:renew-partners
        $due = 0;
        $dueOld = 0;
        RegistrationFeePayment::where('account_type', RegistrationFeePayment::TYPE_MERCHANT)
            ->where('is_grandfathered', false)->whereIn('payment_status', ['paid', 'waived'])
            ->chunkById(500, function ($fees) use (&$due, &$dueOld, $cutoff) {
                foreach ($fees as $fee) {
                    if ($fee->annualRenewalDue()) {
                        $fee->registration_expires_at->lt($cutoff) ? $dueOld++ : $due++;
                    }
                }
            });
        $rows[] = ['registration-fees:renew-partners', 'lapsed annual fee → store hidden (status pending) + renewal payment opened. Already blocked from operating at request time; notify these merchants', $due + $dueOld, 'not held back ('.$dueOld.' lapsed before the window)'];

        // wallets:process-scheduled-payouts
        if (Schema::hasTable('scheduled_payouts')) {
            $payouts = DB::table('scheduled_payouts')->where('enabled', true)->whereNotNull('next_run_at')->where('next_run_at', '<=', now());
            $count = (clone $payouts)->count();
            $amount = (float) (clone $payouts)->join('wallets', 'wallets.user_id', '=', 'scheduled_payouts.user_id')
                ->whereColumn('wallets.balance', '>=', 'scheduled_payouts.threshold')->sum('wallets.balance');
            $rows[] = ['wallets:process-scheduled-payouts', 'due payout schedules → one real payout each (amount = balance)', $count.' (≈PHP '.number_format($amount, 2).')', 'n/a: one payout per schedule, then next occurrence'];
        }

        // wallets:reconcile-topups --days=3 (already bounded)
        if (Schema::hasTable('wallet_top_ups')) {
            $rows[] = ['wallets:reconcile-topups --days=3', 'pending top-ups checked with the gateway', DB::table('wallet_top_ups')->where('status', 'pending')->where('created_at', '>=', now()->subDays(3))->count(), DB::table('wallet_top_ups')->where('status', 'pending')->where('created_at', '<', now()->subDays(3))->count().' (older, not checked)'];
        }

        // payments:retry-webhook-events
        if (Schema::hasTable('payment_webhook_events')) {
            $rows[] = ['payments:retry-webhook-events', 'stored webhooks not yet processed → re-dispatched', DB::table('payment_webhook_events')->whereIn('status', ['received', 'failed', 'processing'])->count(), 'n/a'];
        }

        if (Schema::hasTable('failed_jobs')) {
            $rows[] = ['(queue) failed_jobs', 'jobs that already failed (not retried automatically)', DB::table('failed_jobs')->count(), 'n/a'];
        }

        $this->table(['Job', 'Effect when it runs', 'Will process now', 'Backlog held back'], $rows);
        $this->line('Nothing was changed. Review the held-back rows before enabling the scheduler.');

        return self::SUCCESS;
    }
}
