<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;

class PaymentWebhookEvent extends Model
{
    public const STATUS_RECEIVED = 'received';

    public const STATUS_PROCESSING = 'processing';

    public const STATUS_PROCESSED = 'processed';

    public const STATUS_FAILED = 'failed';

    /** Give up (and keep the row for manual review) after this many attempts. */
    public const MAX_ATTEMPTS = 10;

    protected $fillable = [
        'provider', 'event_key', 'payload', 'status', 'attempts', 'last_error', 'received_at', 'processed_at',
    ];

    protected $casts = [
        'payload' => 'array',
        'received_at' => 'datetime',
        'processed_at' => 'datetime',
    ];

    /**
     * Stable identity for a gateway event so redelivery maps to the same row.
     */
    /**
     * Identity of one gateway event. Preference order (review L2):
     *  1. the provider's own event id (PayMongo `evt_…`): exact per event, stable across redelivery;
     *  2. the normalized fields (Xendit has no envelope id);
     *  3. if those are all empty (an unrecognised payload shape), the raw body, so unrelated events can
     *     never collapse into one "already processed" key.
     */
    public static function keyFor(string $provider, array $payload, ?string $providerEventId = null, string $rawBody = ''): string
    {
        if ($providerEventId !== null && $providerEventId !== '') {
            return hash('sha256', $provider.'|event|'.$providerEventId);
        }

        $fields = [
            (string) ($payload['id'] ?? $payload['reference'] ?? ''),
            (string) ($payload['event_type'] ?? ''),
            strtoupper((string) ($payload['status'] ?? '')),
            (string) ($payload['external_id'] ?? ''),
        ];

        if (implode('', $fields) === '') {
            return hash('sha256', $provider.'|raw|'.$rawBody);
        }

        return hash('sha256', $provider.'|'.implode('|', $fields));
    }
}
