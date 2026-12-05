<?php

namespace App\Events;

use App\Models\Order;
use Illuminate\Broadcasting\PrivateChannel;
use Illuminate\Contracts\Broadcasting\ShouldBroadcastNow;
use Illuminate\Foundation\Events\Dispatchable;

/**
 * Tells riders that the list of open bookings changed. Every active rider can
 * listen, so it names the order and nothing about the people in it; the app
 * then asks the API, which applies each rider's own visibility rules.
 */
class OrderPoolChanged implements ShouldBroadcastNow
{
    use Dispatchable;

    public function __construct(public Order $order) {}

    public function broadcastOn(): array
    {
        return [new PrivateChannel('drivers.nearby')];
    }

    public function broadcastAs(): string
    {
        return 'order.pool.changed';
    }

    public function broadcastWith(): array
    {
        return [
            'order_id' => $this->order->id,
            'status' => $this->order->status,
            'available' => $this->order->isDispatchableToDrivers(),
            'status_version' => (int) $this->order->status_version,
        ];
    }
}
