<?php

namespace App\Models;

use Carbon\CarbonImmutable;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

class ScheduledPayout extends Model
{
    public const TIMEZONE = 'Asia/Manila';

    protected $fillable = ['user_id', 'enabled', 'frequency', 'weekly_day', 'monthly_day', 'time', 'threshold', 'account_provider', 'next_run_at', 'last_run_at', 'last_result', 'last_withdrawal_id'];

    protected $casts = [
        'enabled' => 'boolean',
        'weekly_day' => 'integer',
        'monthly_day' => 'integer',
        'threshold' => 'decimal:2',
        'next_run_at' => 'immutable_datetime',
        'last_run_at' => 'immutable_datetime',
    ];

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    /** Next occurrence strictly after the supplied instant; persisted in UTC. */
    public function nextOccurrence(CarbonImmutable $after): CarbonImmutable
    {
        $day = $after->setTimezone(self::TIMEZONE)->startOfDay();
        for ($i = 0; $i < 32; $i++) {
            $candidate = $day->addDays($i)->setTimeFromTimeString($this->time);
            if ($candidate->lessThanOrEqualTo($after)) {
                continue;
            }
            if ($this->frequency === 'weekly' && $candidate->isoWeekday() !== $this->weekly_day) {
                continue;
            }
            if ($this->frequency === 'monthly' && $candidate->day !== $this->monthly_day) {
                continue;
            }

            return $candidate->utc();
        }

        throw new \LogicException('Invalid scheduled payout configuration.');
    }
}
