<?php

namespace App\Services;

use App\Models\Order;
use App\Models\ScheduledPayout;
use App\Models\Wallet;
use App\Models\WalletWithdrawal;
use Carbon\CarbonImmutable;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;

class ScheduledPayoutService
{
    public function process(int $id): void
    {
        // Consume the occurrence before the external call. A crashed/uncertain
        // payout is never replayed automatically. Reconciliation uses the
        // existing wallet-withdrawal ledger and gateway webhooks.
        $schedule = DB::transaction(function () use ($id) {
            $schedule = ScheduledPayout::whereKey($id)->lockForUpdate()->first();
            if (! $schedule?->enabled || ! $schedule->next_run_at || $schedule->next_run_at->isFuture()) {
                return null;
            }
            if ($schedule->last_result === 'processing') {
                return null; // A previous interrupted attempt requires review.
            }
            $schedule->last_run_at = CarbonImmutable::now();
            $schedule->next_run_at = $schedule->nextOccurrence(CarbonImmutable::now());
            $schedule->last_result = 'processing';
            $schedule->save();

            return $schedule;
        });
        if (! $schedule) {
            return;
        }

        $result = 'failed';
        $withdrawalId = null;
        try {
            $user = $schedule->user;
            if (! $user || ! $user->isDriver() || $user->is_active === false || $user->deactivated_at
                || ! RegistrationFeeService::canAccessOperationalFeatures($user)
                || $user->driverProfile?->status !== 'active') {
                $result = 'account_restricted';
            } elseif (WalletWithdrawal::where('user_id', $user->id)->whereIn('status', WalletWithdrawal::ACTIVE_STATUSES)->exists()) {
                $result = 'withdrawal_pending';
            } elseif (Order::where('driver_id', $user->driverProfile->id)->whereNotIn('status', ['completed', 'cancelled'])->exists()) {
                $result = 'delivery_in_progress';
            } else {
                $balance = (float) Wallet::where('user_id', $user->id)->value('balance');
                if ($balance < (float) $schedule->threshold || $balance < 10) {
                    $result = 'below_threshold';
                } else {
                    $amount = min($balance, 100000);
                    $anomaly = app(AnomalyDetectionService::class)->checkWalletAnomaly($user->id, $amount, 'debit');
                    if (collect($anomaly['anomalies'] ?? [])->contains('severity', 'critical')) {
                        $result = 'security_review';
                    } else {
                        $payout = WalletWithdrawalService::process($user, $amount, (string) $schedule->account_provider);
                        $withdrawalId = $payout['payout']['withdrawal_id'];
                        $result = 'submitted';
                    }
                }
            }
        } catch (\Throwable $error) {
            // Do not expose gateway errors or recipient details in the public API.
            Log::error('Scheduled payout attempt failed', ['schedule_id' => $id, 'exception' => get_class($error)]);
            $result = 'review_required';
        }

        ScheduledPayout::whereKey($id)->update(['last_result' => $result, 'last_withdrawal_id' => $withdrawalId]);
    }
}
