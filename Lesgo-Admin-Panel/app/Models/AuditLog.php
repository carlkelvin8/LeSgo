<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class AuditLog extends Model
{

    /**
     * audit_logs.occurred_at is NOT NULL with no database default (the migrations used
     * `useNow()`, which is not a Laravel column modifier and is silently ignored). Any writer
     * that forgot the column failed, and the error was swallowed, so those audit entries were
     * lost. Default it here so every writer is covered without a production schema change.
     */
    protected static function booted(): void
    {
        static::creating(function (self $log): void {
            if (empty($log->occurred_at)) {
                $log->occurred_at = now();
            }
        });
    }

    public $timestamps = false;

    protected $fillable = [
        'user_id', 'event_type', 'event_category', 'action', 'description',
        'resource_type', 'resource_id', 'old_values', 'new_values', 'ip_address',
        'user_agent', 'session_id', 'request_id', 'risk_level', 'is_suspicious',
        'context', 'metadata', 'occurred_at',
    ];

    protected $casts = [
        'old_values' => 'array',
        'new_values' => 'array',
        'context' => 'array',
        'metadata' => 'array',
        'is_suspicious' => 'boolean',
        'occurred_at' => 'datetime',
    ];

    public function user()
    {
        return $this->belongsTo(User::class)->withTrashed();
    }
}
