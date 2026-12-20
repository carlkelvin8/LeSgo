<?php

declare(strict_types=1);

namespace App\Services;

use App\Models\DocumentVerification;
use App\Models\Order;
use App\Models\SupportTicket;
use App\Models\User;
use Illuminate\Support\Carbon;
use Throwable;

/**
 * Work that is still waiting on an administrator: ID/document verifications,
 * bookings (orders) and support tickets. Only the areas the admin may open are
 * counted, and nothing is cached so a resolved item disappears at once.
 */
class PendingWorkService
{
    /**
     * @return array{total: int, items: list<array{key: string, label: string, count: int, url: string, icon: string, detail: string, oldest: ?string}>}
     */
    public function summary(User $admin): array
    {
        $items = [];

        if ($admin->hasAdminPermission('verifications.manage')) {
            $items[] = $this->verifications();
        }
        if ($admin->hasAdminPermission('orders.view')) {
            $items[] = $this->bookings();
        }
        if ($admin->hasAdminPermission('tickets.manage')) {
            $items[] = $this->tickets();
        }

        $items = array_values(array_filter($items));

        return ['total' => array_sum(array_column($items, 'count')), 'items' => $items];
    }

    private function verifications(): ?array
    {
        return $this->safely(function () {
            $count = DocumentVerification::unresolved()->count();
            $unstarted = $count ? DocumentVerification::unresolved()->where('status', 'pending')->count() : 0;

            return $this->item(
                'verifications', 'Document verifications', $count, 'fa-id-card',
                route('admin.document-verifications.index', ['status' => 'unresolved']),
                $unstarted ? "{$unstarted} not yet reviewed" : '',
                $count ? DocumentVerification::unresolved()->min('submitted_at') : null,
            );
        });
    }

    private function bookings(): ?array
    {
        return $this->safely(function () {
            $count = Order::unresolved()->count();
            $noRider = $count ? Order::unresolved()->waitingForRider()->count() : 0;

            return $this->item(
                'bookings', 'Bookings', $count, 'fa-shopping-cart',
                route('admin.orders.index', ['status' => 'unresolved']),
                $noRider ? "{$noRider} waiting for a rider" : '',
                $count ? Order::unresolved()->min('created_at') : null,
            );
        });
    }

    private function tickets(): ?array
    {
        return $this->safely(function () {
            $count = SupportTicket::unresolved()->count();
            $urgent = $count ? SupportTicket::unresolved()->whereIn('priority', ['high', 'urgent'])->count() : 0;

            return $this->item(
                'tickets', 'Support tickets', $count, 'fa-ticket-alt',
                route('admin.tickets.index', ['status' => 'unresolved']),
                $urgent ? "{$urgent} high or urgent" : '',
                $count ? SupportTicket::unresolved()->min('created_at') : null,
            );
        });
    }

    private function item(string $key, string $label, int $count, string $icon, string $url, string $detail, mixed $oldest): array
    {
        return [
            'key' => $key,
            'label' => $label,
            'count' => $count,
            'url' => $url,
            'icon' => $icon,
            'detail' => $detail,
            'oldest' => $oldest ? 'oldest '.Carbon::parse($oldest)->diffForHumans() : null,
        ];
    }

    /** A missing table or a database hiccup must never take the whole panel down. */
    private function safely(callable $callback): ?array
    {
        try {
            return $callback();
        } catch (Throwable $exception) {
            report($exception);

            return null;
        }
    }
}
