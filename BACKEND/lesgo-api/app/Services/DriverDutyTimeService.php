<?php

namespace App\Services;

use App\Models\DriverProfile;
use Carbon\Carbon;
use Illuminate\Support\Facades\DB;

class DriverDutyTimeService
{
    /** The caller holds the profile row lock, serializing repeated duty updates. */
    public function recordAvailability(DriverProfile $profile, bool $available): void
    {
        $open = DB::table('driver_duty_sessions')
            ->where('driver_profile_id', $profile->id)->whereNull('ended_at');

        if (! $available) {
            $open->update(['ended_at' => now()]);
        } elseif (! $open->exists()) {
            DB::table('driver_duty_sessions')->insert([
                'driver_profile_id' => $profile->id,
                'started_at' => now(),
                'ended_at' => null,
            ]);
        }
    }

    public function hours(int $profileId, ?Carbon $start, ?Carbon $end): float
    {
        $end = $end ? $end->copy()->min(now()) : now();
        $sessions = DB::table('driver_duty_sessions')
            ->where('driver_profile_id', $profileId)
            ->where('started_at', '<', $end)
            ->when($start, fn ($q) => $q->where(fn ($q) => $q
                ->whereNull('ended_at')->orWhere('ended_at', '>', $start)))
            ->get();

        $seconds = 0;
        foreach ($sessions as $session) {
            $from = Carbon::parse($session->started_at, 'UTC');
            if ($start) {
                $from = $from->max($start);
            }
            $to = $session->ended_at ? Carbon::parse($session->ended_at, 'UTC')->min($end) : $end;
            $seconds += max(0, $from->diffInSeconds($to, false));
        }

        return round($seconds / 3600, 4);
    }
}
