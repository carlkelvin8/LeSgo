<?php

namespace App\Support;

use Illuminate\Support\Carbon;

/** See config/scheduler.php: jobs only act automatically on records newer than this cut-off. */
final class SchedulerWindow
{
    public static function backlogCutoff(): Carbon
    {
        return now()->subHours(max(1, (int) config('scheduler.backlog_max_age_hours', 24)));
    }
}
