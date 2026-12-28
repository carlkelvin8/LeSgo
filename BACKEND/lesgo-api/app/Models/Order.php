<?php

namespace App\Models;

use App\Observers\OrderRealtimeObserver;
use App\Services\MediaStorageService;
use Illuminate\Database\Eloquent\Attributes\ObservedBy;
use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;

#[ObservedBy(OrderRealtimeObserver::class)]
class Order extends Model
{
    use HasFactory;

    public const TERMINAL_STATUSES = ['completed', 'cancelled'];

    /** Statuses an order goes through while a rider is working on it. */
    public const RIDER_HELD_STATUSES = [
        'accepted',
        'ready_for_pickup',
        'driver_arrived_at_pickup',
        'in_progress',
        'picked_up',
    ];

    public const DRIVER_DISPATCHABLE_STATUSES = [
        'pending',
        'searching_driver',
        'ready_for_pickup',
    ];

    protected $appends = [
        'proof_image_urls',
    ];

    protected $fillable = [
        'customer_id',
        'partner_id',
        'partner_branch_id',
        'driver_id',
        'service_id',
        'pickup_address_id',
        'dropoff_address_id',
        // Inline address fields
        'pickup_address',
        'pickup_lat',
        'pickup_lng',
        'pickup_contact_name',
        'pickup_contact_phone',
        'dropoff_address',
        'dropoff_lat',
        'dropoff_lng',
        'dropoff_contact_name',
        'dropoff_contact_phone',
        'notes',
        'proof_images',
        'proof_uploaded_at',
        'item_description',
        'estimated_weight_kg',
        // Status & timing
        'status',
        'scheduled_at',
        'scheduled_delivery_time',  // When customer wants delivery
        'accepted_at',
        'ready_for_pickup_at',
        'driver_arrived_at_pickup',
        'in_progress_at',
        'picked_up_at',
        'completed_at',
        'cancelled_at',
        // Distance & fare
        'estimated_distance_m',
        'actual_distance_m',
        'estimated_fare',
        'fare_breakdown',
        'actual_fare',
        'partner_share',
        'driver_share',
        'platform_fee',
        // Payment
        'payment_method',
        'payment_status',
        'voucher_code',
        'discount_amount',
        'vehicle_type',
        'passenger_name',
        'cancel_reason',
        'meta',
    ];

    /** Request bookkeeping; no app needs it. */
    protected $hidden = ['idempotency_key', 'idempotency_hash'];

    protected $casts = [
        'scheduled_at' => 'datetime',
        'scheduled_delivery_time' => 'datetime',  // Customer's preferred delivery time
        'accepted_at' => 'datetime',
        'ready_for_pickup_at' => 'datetime',
        'driver_arrived_at_pickup' => 'datetime',
        'in_progress_at' => 'datetime',
        'picked_up_at' => 'datetime',
        'completed_at' => 'datetime',
        'cancelled_at' => 'datetime',
        'returned_to_pool_at' => 'datetime',
        'proof_uploaded_at' => 'datetime',
        'created_at' => 'datetime',
        'updated_at' => 'datetime',

        'estimated_distance_m' => 'integer',
        'actual_distance_m' => 'integer',

        'pickup_lat' => 'decimal:7',
        'pickup_lng' => 'decimal:7',
        'dropoff_lat' => 'decimal:7',
        'dropoff_lng' => 'decimal:7',

        'estimated_fare' => 'decimal:2',
        'fare_breakdown' => 'array',
        'actual_fare' => 'decimal:2',
        'discount_amount' => 'decimal:2',
        'partner_share' => 'decimal:2',
        'driver_share' => 'decimal:2',
        'platform_fee' => 'decimal:2',

        'meta' => 'array',
        'proof_images' => 'array',
        'status_version' => 'integer',
    ];

    // ── Query scopes ─────────────────────────────────────────────────────────

    public function scopeActive($query)
    {
        return $query->whereNotIn('status', self::TERMINAL_STATUSES);
    }

    /**
     * Orders that an unassigned driver may safely discover or accept.
     *
     * Keep this query equivalent to isDispatchableToDrivers() so API lists,
     * notifications, and assignment jobs share one source of truth.
     */
    public function scopeDispatchableToDrivers($query)
    {
        return $query
            ->whereNull('driver_id')
            ->whereIn('status', self::DRIVER_DISPATCHABLE_STATUSES)
            ->where(function ($paymentQuery) {
                $paymentQuery->whereNull('payment_method')
                    ->orWhere('payment_method', 'cash')
                    ->orWhere('payment_status', 'paid');
            })
            ->due()
            ->where(function ($metaQuery) {
                $metaQuery->whereNull('meta')
                    ->orWhereNull('meta->manual_assignment')
                    ->orWhere('meta->manual_assignment', false);
            });
    }

    /** Orders whose scheduled time, if they have one, has come. */
    public function scopeDue($query)
    {
        foreach (['scheduled_at', 'scheduled_delivery_time'] as $time) {
            $query->where(fn ($q) => $q->whereNull($time)->orWhere($time, '<=', now()));
        }

        return $query;
    }

    /**
     * Orders whose search for a rider began before $cutoff. It begins when riders
     * can first take the order, not when it was placed: once it is due, released
     * by the scheduler, paid online, or given up by its rider.
     */
    public function scopeUnclaimedSince($query, \DateTimeInterface $cutoff)
    {
        $query->where('created_at', '<', $cutoff);

        foreach (['returned_to_pool_at', 'scheduled_at', 'scheduled_delivery_time'] as $start) {
            $query->where(fn ($q) => $q->whereNull($start)->orWhere($start, '<', $cutoff));
        }

        return $query;
    }

    public function scopeForCustomer($query, int $customerId)
    {
        return $query->where('customer_id', $customerId);
    }

    public function scopeForDriver($query, int $driverProfileId)
    {
        return $query->where('driver_id', $driverProfileId);
    }

    public function scopeForPartner($query, int $partnerId)
    {
        return $query->where('partner_id', $partnerId);
    }

    public function scopeScheduled($query)
    {
        return $query->where('status', 'scheduled')
            ->whereNotNull('scheduled_delivery_time');
    }

    public function scopeReadyToAssign($query)
    {
        return $query->where('status', 'scheduled')
            ->whereNotNull('scheduled_delivery_time')
            ->where('scheduled_delivery_time', '<=', now());
    }

    public function isPaymentReadyForDriver(): bool
    {
        $method = strtolower((string) ($this->payment_method ?? 'cash'));

        return $method === 'cash'
            || strtolower((string) $this->payment_status) === 'paid';
    }

    public function isDispatchableToDrivers(): bool
    {
        if ($this->driver_id !== null) {
            return false;
        }

        if (! in_array(strtolower((string) $this->status), self::DRIVER_DISPATCHABLE_STATUSES, true)) {
            return false;
        }

        if (! $this->isPaymentReadyForDriver()) {
            return false;
        }

        if ($this->scheduled_at?->isFuture() || $this->scheduled_delivery_time?->isFuture()) {
            return false;
        }

        $meta = is_array($this->meta) ? $this->meta : [];

        return empty($meta['manual_assignment']);
    }

    /**
     * Take the rider off this order and offer it to the others again. Refund the
     * rider's hold first, and publish the order once the transaction commits.
     */
    public function returnToPool(): void
    {
        $this->driver_id = null;
        $this->accepted_at = null;
        $this->driver_arrived_at_pickup = null;
        $this->in_progress_at = null;
        // The next rider starts from the customer's quote, not from this rider's trip.
        $this->actual_distance_m = null;
        $this->actual_fare = null;
        // Shares are recalculated for whoever accepts next (columns are NOT NULL).
        $this->driver_share = 0;
        $this->platform_share = 0;
        $this->status = $this->partner_id
            ? ($this->ready_for_pickup_at ? 'ready_for_pickup' : 'searching_driver')
            : 'pending';
        $this->returned_to_pool_at = now();
        $this->save();
    }

    /**
     * Whether the store or the rider already got their money. Stays true if the order is
     * reopened, because the money is not taken back then. An order that was never completed
     * can only have these marks from the order it was copied from.
     */
    public function hasSettledPayouts(): bool
    {
        $meta = is_array($this->meta) ? $this->meta : [];

        return $this->completed_at !== null
            && (! empty($meta['merchant_settled'])
                || ! empty($meta['driver_settled'])
                || ! empty($meta['driver_hold_adjusted']));
    }

    public function customer()
    {
        return $this->belongsTo(User::class, 'customer_id');
    }

    public function partner()
    {
        return $this->belongsTo(Partner::class, 'partner_id');
    }

    public function partnerBranch()
    {
        return $this->belongsTo(PartnerBranch::class, 'partner_branch_id');
    }

    public function driverProfile()
    {
        // Note: driver_id references driver_profiles.id (not users.id)
        return $this->belongsTo(DriverProfile::class, 'driver_id');
    }

    public function service()
    {
        return $this->belongsTo(Service::class, 'service_id');
    }

    public function pickupAddress()
    {
        return $this->belongsTo(Address::class, 'pickup_address_id');
    }

    public function dropoffAddress()
    {
        return $this->belongsTo(Address::class, 'dropoff_address_id');
    }

    public function payments()
    {
        return $this->hasMany(Payment::class, 'order_id');
    }

    public function lesbuyItems()
    {
        return $this->hasMany(LesbuyItem::class, 'order_id');
    }

    /**
     * Get the tracking events for this order.
     */
    public function trackingEvents()
    {
        return $this->hasMany(OrderTrackingEvent::class);
    }

    /**
     * Get the reviews for this order.
     */
    public function reviews()
    {
        return $this->hasMany(RatingReview::class);
    }

    /**
     * Get the support tickets for this order.
     */
    public function supportTickets()
    {
        return $this->hasMany(SupportTicket::class);
    }

    /**
     * Get the driver user (for tracking events).
     */
    public function driver()
    {
        return $this->hasOneThrough(
            User::class,
            DriverProfile::class,
            'id',
            'id',
            'driver_id',
            'user_id'
        );
    }

    /**
     * Get the social shares for this order.
     */
    public function socialShares()
    {
        return $this->hasMany(SocialShare::class);
    }

    /**
     * Get the geofence events for this order.
     */
    public function geofenceEvents()
    {
        return $this->hasMany(GeofenceEvent::class);
    }

    /**
     * Get the chat conversation for this order.
     */
    public function chatConversation()
    {
        return $this->hasOne(ChatConversation::class);
    }

    /**
     * Get the driver locations for this order.
     */
    public function driverLocations()
    {
        return $this->hasMany(DriverLocation::class);
    }

    /**
     * Absolute URLs for proof-of-delivery images (customer/rider apps).
     */
    public function getProofImageUrlsAttribute(): array
    {
        $images = $this->proof_images ?? [];
        if (! is_array($images)) {
            return [];
        }

        return array_values(array_filter(array_map(function ($path) {
            if ($path === null || $path === '') {
                return null;
            }

            $value = trim((string) $path);
            if ($value === '') {
                return null;
            }

            if (str_starts_with($value, 'http://') || str_starts_with($value, 'https://')) {
                return MediaStorageService::rewriteLegacyApiStorageUrl($value);
            }

            $normalized = ltrim(str_replace('\\', '/', $value), '/');
            if (preg_match('#^proof_images/(\d+)/([^/]+)$#', $normalized, $matches)) {
                return MediaStorageService::publicUrl($normalized)
                    ?? url('/api/v1/proof-images/'.$matches[1].'/'.$matches[2]);
            }

            return MediaStorageService::publicUrl($normalized)
                ?? url('/api/v1/storage/'.$normalized);
        }, $images)));
    }
}
