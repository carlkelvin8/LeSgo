<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Factories\HasFactory;
use Illuminate\Database\Eloquent\Model;

class Order extends Model
{
    use HasFactory;

    /** Order statuses the LesGo API and apps use, with admin labels. */
    public const STATUS_LABELS = [
        'pending' => 'Pending',
        'scheduled' => 'Scheduled',
        'searching_driver' => 'Searching rider',
        'ready_for_pickup' => 'Ready for pickup',
        'accepted' => 'Accepted',
        'driver_arrived_at_pickup' => 'Rider at pickup',
        'in_progress' => 'In progress',
        'picked_up' => 'Picked up',
        'in_transit' => 'In transit',
        'completed' => 'Completed',
        'cancelled' => 'Cancelled',
    ];

    public const PAYMENT_STATUS_LABELS = [
        'pending' => 'Pending',
        'paid' => 'Paid',
        'failed' => 'Failed / not paid',
        'refunded' => 'Refunded',
    ];

    private const CASH_METHODS = ['cash', 'cod'];

    public const FINAL_STATUSES = ['completed', 'delivered', 'cancelled'];

    private const WAITING_FOR_RIDER_STATUSES = ['pending', 'searching_driver', 'ready_for_pickup'];

    /** Bookings not finished yet. Ones scheduled for later are not due, so they do not count. */
    public function scopeUnresolved($query)
    {
        return $query->whereNotIn('status', self::FINAL_STATUSES)
            ->where(fn ($q) => $q->where('status', '!=', 'scheduled')
                ->orWhereRaw('COALESCE(scheduled_delivery_time, scheduled_at) IS NULL')
                ->orWhereRaw('COALESCE(scheduled_delivery_time, scheduled_at) <= ?', [now()->toDateTimeString()]));
    }

    public function scopeWaitingForRider($query)
    {
        return $query->whereNull('driver_id')->whereIn('status', self::WAITING_FOR_RIDER_STATUSES);
    }

    public function statusLabel(): string
    {
        return self::STATUS_LABELS[$this->status]
            ?? ucfirst(str_replace('_', ' ', (string) $this->status));
    }

    /**
     * What the payment really is. The API marks the payment of any order
     * cancelled before payment as "failed"; for cash that only means the rider
     * never collected it, so it must not read as a failed payment.
     *
     * @return array{status: string, label: string}
     */
    public function paymentDisplay(): array
    {
        $payment = (string) $this->payment_status;
        $isCash = in_array(strtolower((string) ($this->payment_method ?? 'cash')), self::CASH_METHODS, true);

        if ($this->status === 'cancelled' && in_array($payment, ['pending', 'failed'], true)) {
            return ['status' => 'inactive', 'label' => $isCash ? 'Not collected' : 'Not paid'];
        }

        if ($isCash && $payment === 'pending') {
            return ['status' => 'pending', 'label' => 'Cash on delivery'];
        }

        return [
            'status' => $payment,
            'label' => self::PAYMENT_STATUS_LABELS[$payment] ?? ucfirst(str_replace('_', ' ', $payment)),
        ];
    }

    /** Adds items_total: the item subtotal, priced like the API charges it. */
    public function scopeWithItemsTotal($query)
    {
        $items = (new LesbuyItem)->getTable();

        return $query->select($this->getTable().'.*')->selectSub(
            LesbuyItem::query()
                ->selectRaw('COALESCE(SUM(COALESCE(actual_price, estimated_price, 0) * quantity), 0)')
                ->whereColumn($items.'.order_id', $this->getTable().'.id'),
            'items_total'
        );
    }

    /** Fare plus item subtotal minus discount, as the customer is charged. */
    public function totalAmount(): float
    {
        $fare = (float) ($this->actual_fare ?? $this->estimated_fare ?? 0);
        $items = (float) ($this->items_total ?? 0);

        return max(0, round($fare + $items - (float) ($this->discount_amount ?? 0), 2));
    }

    protected $fillable = [
        'customer_id',
        'partner_id',
        'driver_id',
        'service_id',
        'pickup_address_id',
        'dropoff_address_id',
        'status',
        'scheduled_at',
        'accepted_at',
        'picked_up_at',
        'completed_at',
        'cancelled_at',
        'estimated_distance_m',
        'actual_distance_m',
        'estimated_fare',
        'actual_fare',
        'partner_share',
        'driver_share',
        'platform_fee',
        'payment_method',
        'payment_status',
        'cancel_reason',
        'meta',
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
    ];

    protected function casts(): array
    {
        return [
            'scheduled_at' => 'datetime',
            'accepted_at' => 'datetime',
            'picked_up_at' => 'datetime',
            'completed_at' => 'datetime',
            'cancelled_at' => 'datetime',
            'meta' => 'array',
            'fare_breakdown' => 'array',
            'proof_images' => 'array',
            'proof_uploaded_at' => 'datetime',
        ];
    }

    public function customer()
    {
        return $this->belongsTo(User::class, 'customer_id')->withTrashed();
    }

    public function partner()
    {
        return $this->belongsTo(Partner::class);
    }

    public function driver()
    {
        return $this->belongsTo(DriverProfile::class);
    }

    public function service()
    {
        return $this->belongsTo(Service::class);
    }

    public function branch()
    {
        return $this->belongsTo(PartnerBranch::class, 'partner_branch_id');
    }

    public function proofImageUrls(): array
    {
        $images = $this->proof_images ?? [];
        if (! is_array($images)) {
            return [];
        }
        $urls = [];
        foreach ($images as $image) {
            $url = is_array($image) ? ($image['url'] ?? $image['image_url'] ?? $image['path'] ?? null) : $image;
            if (! is_string($url)) {
                continue;
            }
            if (filter_var($url, FILTER_VALIDATE_URL) && in_array(strtolower(parse_url($url, PHP_URL_SCHEME) ?? ''), ['https', 'http'], true)) {
                $urls[] = $url;
            } elseif (preg_match('#^(?:/?storage/)?[a-zA-Z0-9_/-]+\\.(?:png|jpe?g|webp|gif)$#i', $url) && ! str_contains($url, '..')) {
                $urls[] = asset('storage/'.preg_replace('#^/?storage/#', '', $url));
            }
        }

        return array_values(array_unique($urls));
    }

    public function payments()
    {
        return $this->hasMany(Payment::class);
    }

    public function trackingEvents()
    {
        return $this->hasMany(OrderTrackingEvent::class)->latest('event_time');
    }

    public function lesbuyItems()
    {
        return $this->hasMany(LesbuyItem::class);
    }
}
