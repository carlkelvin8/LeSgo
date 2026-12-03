<?php

namespace App\Console\Commands;

use App\Models\ScheduledPayout;
use App\Services\ScheduledPayoutService;
use Illuminate\Console\Command;

class ProcessScheduledPayouts extends Command
{
    protected $signature = 'wallets:process-scheduled-payouts';

    protected $description = 'Process opted-in rider payout schedules that are due';

    public function handle(ScheduledPayoutService $service): int
    {
        ScheduledPayout::where('enabled', true)->where('next_run_at', '<=', now())
            ->where(fn ($query) => $query->whereNull('last_result')->orWhere('last_result', '!=', 'processing'))
            ->chunkById(100, function ($schedules) use ($service) {
                foreach ($schedules as $schedule) {
                    $service->process($schedule->id);
                }
            });

        return self::SUCCESS;
    }
}
