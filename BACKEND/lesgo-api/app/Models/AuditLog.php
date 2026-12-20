<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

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

    use HasFactory;

    protected $table = 'audit_logs';

    protected $fillable = [
        'user_id',
        'event_type',
        'event_category',
        'action',
        'model',
        'model_id',
        'resource_type',
        'resource_id',
        'changes',
        'old_values',
        'new_values',
        'ip_address',
        'user_agent',
        'session_id',
        'request_id',
        'risk_level',
        'is_suspicious',
        'context',
        'metadata',
        'occurred_at',
        'created_at',
    ];

    protected $casts = [
        'old_values' => 'array',
        'new_values' => 'array',
        'context' => 'array',
        'metadata' => 'array',
        'is_suspicious' => 'boolean',
        'occurred_at' => 'datetime',
    ];

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    /**
     * Scope for high-risk events
     */
    public function scopeHighRisk($query)
    {
        return $query->whereIn('risk_level', ['high', 'critical']);
    }

    /**
     * Scope for suspicious events
     */
    public function scopeSuspicious($query)
    {
        return $query->where('is_suspicious', true);
    }

    /**
     * Scope for recent events
     */
    public function scopeRecent($query, int $hours = 24)
    {
        return $query->where('occurred_at', '>=', now()->subHours($hours));
    }

    /**
     * Get risk level color for UI
     */
    public function getRiskColorAttribute(): string
    {
        return match($this->risk_level) {
            'low' => 'green',
            'medium' => 'yellow',
            'high' => 'orange',
            'critical' => 'red',
            default => 'gray'
        };
    }
}