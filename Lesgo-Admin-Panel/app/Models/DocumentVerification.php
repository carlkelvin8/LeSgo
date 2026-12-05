<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class DocumentVerification extends Model
{
    protected $fillable = [
        'user_id', 'verified_by', 'document_type', 'document_number',
        'document_urls', 'description', 'status', 'rejection_reason',
        'admin_notes', 'submitted_at', 'reviewed_at', 'expires_at',
        'metadata', 'verification_attempts', 'last_attempt_at',
    ];

    protected $casts = [
        'document_urls' => 'array',
        'metadata' => 'array',
        'submitted_at' => 'datetime',
        'reviewed_at' => 'datetime',
        'expires_at' => 'datetime',
        'last_attempt_at' => 'datetime',
    ];

    public const UNRESOLVED_STATUSES = ['pending', 'under_review'];

    /** Still waiting for an admin's decision, from an account that still exists. */
    public function scopeUnresolved($query)
    {
        return $query->whereIn('status', self::UNRESOLVED_STATUSES)->whereHas('user', fn ($user) => $user->withoutTrashed());
    }

    public function user()
    {
        return $this->belongsTo(User::class)->withTrashed();
    }

    public function verifier()
    {
        return $this->belongsTo(User::class, 'verified_by')->withTrashed();
    }
}
