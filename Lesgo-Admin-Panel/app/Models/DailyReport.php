<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Carbon;

class DailyReport extends Model
{
    /** Report days follow the Philippine calendar; timestamps are stored in UTC. */
    public const TIMEZONE = 'Asia/Manila';

    protected $fillable = [
        'report_date', 'total_orders', 'completed_orders', 'cancelled_orders',
        'new_users', 'new_drivers', 'total_revenue', 'avg_fare',
        'total_distance_km', 'meta',
    ];

    protected $casts = [
        'report_date' => 'date',
        'total_revenue' => 'decimal:2',
        'avg_fare' => 'decimal:2',
        'meta' => 'array',
    ];

    /**
     * First and last second of a report day, in the timezone timestamps are stored in.
     *
     * @return array{0: Carbon, 1: Carbon}
     */
    public static function dayBounds(string $date): array
    {
        $start = Carbon::parse($date, self::TIMEZONE)->startOfDay();
        $stored = config('app.timezone');

        return [$start->copy()->setTimezone($stored), $start->copy()->endOfDay()->setTimezone($stored)];
    }

    /** The report day a stored timestamp belongs to. */
    public static function dayOf(mixed $timestamp): string
    {
        return Carbon::parse($timestamp)->setTimezone(self::TIMEZONE)->toDateString();
    }
}
