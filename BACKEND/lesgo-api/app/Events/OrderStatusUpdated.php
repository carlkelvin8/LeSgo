<?php

namespace App\Events;

use App\Models\Order;
use Illuminate\Broadcasting\InteractsWithSockets;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;
use Illuminate\Foundation\Events\Dispatchable;

/**
 * Sent in the request that made the change (no queue worker involved) so the
 * apps see it within a second. Dispatched by OrderRealtimeObserver after commit.
 * Carries identifiers only: apps fetch details through the authorised API.
 */
class OrderStatusUpdated implements ShouldBroadcastNow
{
    use Dispatchable, InteractsWithSockets;

    public function __construct(
        public Order $order,
        public string $previousStatus,
        public string $newStatus,
        public ?array $metadata = null,
        public ?int $previousDriverUserId = null,
    ) {}

    public function broadcastOn(): array
    {
        $channels = [
            new PrivateChannel("user.{$this->order->customer_id}"),
            new PrivateChannel("order.{$this->order->id}"),
        ];

        if ($this->order->partner_id) {
            $channels[] = new PrivateChannel("orders.partner.{$this->order->partner_id}");
        }

        foreach (array_unique(array_filter([$this->order->driver?->id, $this->previousDriverUserId])) as $driverUserId) {
            $channels[] = new PrivateChannel("driver.{$driverUserId}");
        }

        return $channels;
    }

    public function broadcastAs(): string
    {
        return 'order.status.updated';
    }

    public function broadcastWith(): array
    {
        $version = (int) $this->order->status_version;

        return [
            'order_id' => $this->order->id,
            'previous_status' => $this->previousStatus,
            'new_status' => $this->newStatus,
            'status_version' => $version,
            'order' => [
                'id' => $this->order->id,
                'status' => $this->order->status,
                'status_version' => $version,
                'payment_status' => $this->order->payment_status,
                'customer_id' => $this->order->customer_id,
                'partner_id' => $this->order->partner_id,
                'driver_id' => $this->order->driver_id,
                'service_id' => $this->order->service_id,
                'accepted_at' => $this->order->accepted_at?->toISOString(),
                'ready_for_pickup_at' => $this->order->ready_for_pickup_at?->toISOString(),
                'picked_up_at' => $this->order->picked_up_at?->toISOString(),
                'completed_at' => $this->order->completed_at?->toISOString(),
                'cancelled_at' => $this->order->cancelled_at?->toISOString(),
                'updated_at' => $this->order->updated_at?->toISOString(),
            ],
            'metadata' => $this->metadata,
            'timestamp' => now()->toISOString(),
        ];
    }
}
