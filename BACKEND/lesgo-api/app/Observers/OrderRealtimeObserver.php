<?php

namespace App\Observers;

use App\Events\OrderPoolChanged;
use App\Events\OrderStatusUpdated;
use App\Models\DriverProfile;
use App\Models\Order;
use App\Support\Realtime;

/**
 * Announces every change the apps display, whoever made it (API, job, command
 * or webhook), once the database has committed it.
 *
 * `status_version` only ever grows, so a client can drop an event or a response
 * that is older than what it already shows.
 */
class OrderRealtimeObserver
{
    private const WATCHED = ['status', 'driver_id', 'ready_for_pickup_at', 'payment_status'];

    public function creating(Order $order): void
    {
        $order->status_version = $this->nextVersion($order);
    }

    public function updating(Order $order): void
    {
        if ($order->isDirty(self::WATCHED)) {
            $order->status_version = $this->nextVersion($order);
        }
    }

    public function created(Order $order): void
    {
        $this->announce($order, '', null);
    }

    public function updated(Order $order): void
    {
        if ($order->wasChanged(self::WATCHED)) {
            $this->announce($order, (string) $order->getOriginal('status'), $order->getOriginal('driver_id'));
        }
    }

    /** Milliseconds, bumped past the stored value if two changes share one. */
    private function nextVersion(Order $order): int
    {
        return max((int) ($order->getRawOriginal('status_version') ?? 0) + 1, now()->getTimestampMs());
    }

    private function announce(Order $order, string $previousStatus, mixed $previousDriverId): void
    {
        $orderId = $order->getKey();
        $version = (int) $order->getAttributes()['status_version'];

        Realtime::afterCommit($order->getConnection(), function () use ($orderId, $version, $previousStatus, $previousDriverId) {
            $current = Order::find($orderId);

            // A later save in the same transaction announces the final state.
            if (! $current || (int) $current->status_version !== $version) {
                return;
            }

            $previousDriverUserId = $previousDriverId && (int) $previousDriverId !== (int) $current->driver_id
                ? DriverProfile::whereKey($previousDriverId)->value('user_id')
                : null;

            event(new OrderStatusUpdated(
                $current,
                $previousStatus,
                (string) $current->status,
                previousDriverUserId: $previousDriverUserId ? (int) $previousDriverUserId : null,
            ));

            if (in_array($current->status, Order::DRIVER_DISPATCHABLE_STATUSES, true)
                || in_array($previousStatus, Order::DRIVER_DISPATCHABLE_STATUSES, true)) {
                event(new OrderPoolChanged($current));
            }
        });
    }
}
