<?php

\Illuminate\Support\Facades\Schedule::command('registration-fees:renew-partners')->hourly()->withoutOverlapping();
\Illuminate\Support\Facades\Schedule::command('registration-fees:remind-renewals')->dailyAt('09:00')->withoutOverlapping();

use App\Jobs\AutoCancelStaleOrdersJob;
use App\Jobs\ExpireDriverTokensJob;
use App\Jobs\GenerateDailyReportJob;
use App\Models\DailyReport;
use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

// Auto-cancel orders pending/searching_driver for > 30 minutes
Schedule::job(new AutoCancelStaleOrdersJob, 'default')->everyFiveMinutes();

// Reassign orders stuck in "accepted" for > 10 minutes (driver went offline)
Schedule::command('orders:reassign-stale --timeout=10')->everyFiveMinutes();

// Process scheduled orders ready for assignment — runs every minute
Schedule::command('orders:process-scheduled')->everyMinute();

Schedule::command('wallets:process-scheduled-payouts')->everyMinute()->withoutOverlapping();

// Credit LesPay top-ups paid at the gateway whose webhook/confirm was missed.
Schedule::command('wallets:reconcile-topups --days=3')->everyFiveMinutes()->withoutOverlapping();

// Revoke tokens for suspended drivers — runs nightly at 02:00
Schedule::job(new ExpireDriverTokensJob, 'default')->dailyAt('02:00');

// Generate yesterday's daily report — runs at 00:05 Philippine time every day
Schedule::job(new GenerateDailyReportJob, 'default')->dailyAt('00:05')->timezone(DailyReport::TIMEZONE);

// Monitor failed jobs every 15 minutes — alerts if > 5 failures in last hour
Schedule::command('queue:monitor-failed --threshold=5')->everyFifteenMinutes();

// Prune driver location history — nightly at 03:00
Schedule::command('driver-locations:cleanup --days=30')->dailyAt('03:00');

Artisan::command('customers:audit-phone-verification', function () {
    $customers = \App\Models\User::query()->where('role', 'customer');
    $missing = (clone $customers)->where(function ($query) {
        $query->whereNull('phone_number')->orWhereRaw("TRIM(phone_number) = ''");
    })->count();
    $unverified = (clone $customers)->whereNotNull('phone_number')
        ->whereRaw("TRIM(phone_number) <> ''")->whereNull('phone_verified_at')->count();

    $this->table(['Status', 'Active and inactive customer accounts'], [
        ['No linked number', $missing],
        ['Linked but unverified', $unverified],
    ]);
})->purpose('Count existing customers who need phone verification');

// Safety net for the durable webhook inbox: re-dispatch events that were stored but never processed.
Schedule::command('payments:retry-webhook-events')->everyMinute()->withoutOverlapping();
